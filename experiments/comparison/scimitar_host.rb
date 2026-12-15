# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimitar"
require "tmpdir"
require "fileutils"
require_relative "database"

# Native reference host: use Scimitar's ActiveRecord controller and mappings.
# The host supplies tenant authentication, model scope and database constraints.
class ComparisonApplication < Rails::Application
  config.root = File.expand_path("../scimitar", __dir__)
  config.load_defaults 8.1
  config.eager_load = false
  config.secret_key_base = "synthetic-comparison-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_dispatch.show_exceptions = :rescuable
  config.action_controller.allow_forgery_protection = false
  config.active_record.maintain_test_schema = false
end
ComparisonApplication.initialize!
if ENV["COMPARISON_BENCHMARK"] == "1"
  benchmark_db = Dir.mktmpdir("scimitar-benchmark-")
  ComparisonDatabase.connect!({ adapter: "sqlite3", database: File.join(benchmark_db, "benchmark.sqlite3"), timeout: 5000 })
  at_exit do
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.remove_entry(benchmark_db)
  end
else
  ComparisonDatabase.connect!({ adapter: "sqlite3", database: ":memory:" })
end
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :comparison_users do |t|
    t.string :scope_key, null: false
    t.string :user_name, null: false
    t.boolean :active, default: true, null: false
    if ENV["COMPARISON_SUITE"] == "parity"
      %i[external_id first_name last_name work_email home_email department employee_number badge_code title].each { |name| t.string name }
    end
    t.timestamps
  end
  add_index :comparison_users, %i[scope_key user_name], unique: true
  create_table :comparison_groups do |t|
    t.string :scope_key, null: false
    t.string :display_name, null: false
    t.timestamps
  end
  create_table :comparison_groups_users, id: false do |t|
    t.references :comparison_group, null: false, foreign_key: true
    t.references :comparison_user, null: false, foreign_key: true
  end
  add_index :comparison_groups_users, %i[comparison_group_id comparison_user_id], unique: true, name: "comparison_membership_unique"
end

if ENV["COMPARISON_SUITE"] == "parity"
  require_relative "scimitar_parity"
end

module ComparisonScope
  def self.current = Thread.current[:r4_scope]
  def self.within(value)
    previous = current
    Thread.current[:r4_scope] = value
    yield
  ensure
    Thread.current[:r4_scope] = previous
  end
end

class ComparisonUser < ActiveRecord::Base
  has_and_belongs_to_many :comparison_groups, join_table: :comparison_groups_users
  before_validation { self.scope_key ||= ComparisonScope.current }
  validates :scope_key, :user_name, presence: true
  validates :user_name, uniqueness: { scope: :scope_key }
  def self.scim_resource_type = Scimitar::Resources::User
  def self.scim_attributes_map
    core = { id: :id, userName: :user_name, active: :active,
      groups: [{ list: :comparison_groups, using: { value: :id, display: :display_name } }] }
    return core unless ENV["COMPARISON_SUITE"] == "parity"

    core.merge(externalId: :external_id, name: { givenName: :first_name, familyName: :last_name },
      emails: [{ match: "type", with: "work", using: { value: :work_email, primary: true } },
        { match: "type", with: "home", using: { value: :home_email, primary: false } }],
      department: :department, employeeNumber: :employee_number, badgeCode: :badge_code, title: :title)
  end
  def self.scim_mutable_attributes = nil
  def self.scim_queryable_attributes
    core = { 'id' => { column: :id }, 'userName' => { column: :user_name }, 'active' => { column: :active } }
    return core unless ENV["COMPARISON_SUITE"] == "parity"

    core.merge('externalId' => { column: :external_id }, 'name.givenName' => { column: :first_name },
      'emails.value' => { columns: [:work_email, :home_email] }, 'department' => { column: :department })
  end
  if ENV["COMPARISON_SUITE"] == "parity"
    def self.scim_timestamps_map = { created: :created_at, lastModified: :updated_at }
  end
  include Scimitar::Resources::Mixin
end

class ComparisonGroup < ActiveRecord::Base
  has_and_belongs_to_many :comparison_users, join_table: :comparison_groups_users
  before_validation { self.scope_key ||= ComparisonScope.current }
  validates :scope_key, :display_name, presence: true
  def self.scim_resource_type = Scimitar::Resources::Group
  def self.scim_attributes_map
    lookup = if ENV["COMPARISON_PROFILE"] == "batch-lookup"
      # Documented native batch mapping: one scoped relation for all requested IDs.
      # Check every distinct requested ID; never silently drop unknown members.
      { find_all_with: ->(entries) {
        ids = entries.map { |entry| entry.fetch("value").to_s }.uniq
        rows = ComparisonUser.where(scope_key: ComparisonScope.current, id: ids).to_a
        raise ActiveRecord::RecordNotFound unless rows.map { |row| row.id.to_s }.sort == ids.sort
        rows
      } }
    else
      { find_with: ->(entry) {
        ComparisonUser.where(scope_key: ComparisonScope.current).find_by!(id: entry.fetch("value"))
      } }
    end
    { id: :id, displayName: :display_name,
      members: [{ list: :comparison_users, using: { value: :id } }.merge(lookup)] }
  end
  def self.scim_mutable_attributes = nil
  def self.scim_queryable_attributes = { 'id' => { column: :id }, 'displayName' => { column: :display_name } }
  include Scimitar::Resources::Mixin
end

class ComparisonUsersController < Scimitar::ActiveRecordBackedResourcesController
  if ENV["COMPARISON_SUITE"] == "parity"
    def create
      super do |record|
        record.title = "Host verified" if record.title == "Verify me"
        record.save!
      end
    end
  end

  protected
  def storage_class = ComparisonUser
  def storage_scope = ComparisonUser.where(scope_key: ComparisonScope.current)
end

class ComparisonGroupsController < Scimitar::ActiveRecordBackedResourcesController
  protected
  def storage_class = ComparisonGroup
  def storage_scope = ComparisonGroup.where(scope_key: ComparisonScope.current)
end

Scimitar.engine_configuration = Scimitar::EngineConfiguration.new(
  custom_authenticator: proc { %w[a b].include?(ComparisonScope.current) }
)
ComparisonApplication.routes.draw do
  resources = { "Users" => "comparison_users", "Groups" => "comparison_groups" }
  resources["Devices"] = "comparison_devices" if ENV["COMPARISON_SUITE"] == "parity"
  resources.each do |resource, controller|
    path = "/scim/v2/#{resource}"
    get path, to: "#{controller}#index"
    get "#{path}/:id", to: "#{controller}#show"
    post path, to: "#{controller}#create"
    put "#{path}/:id", to: "#{controller}#replace"
    patch "#{path}/:id", to: "#{controller}#update"
    delete "#{path}/:id", to: "#{controller}#destroy"
  end
  mount Scimitar::Engine, at: "/scim/v2"
end

module ComparisonHost
  def self.app
    ->(env) {
      token = /\ABearer ([ab])\z/.match(env.fetch("HTTP_AUTHORIZATION", ""))&.[](1)
      ComparisonScope.within(token) { ComparisonApplication.call(env) }
    }
  end
  def self.version = Gem.loaded_specs.fetch("scimitar").version.to_s
  def self.reset
    ActiveRecord::Base.connection_pool.with_connection { |db| db.execute("DELETE FROM comparison_groups_users") }
    ComparisonGroup.delete_all
    ComparisonUser.delete_all
    ComparisonDevice.delete_all if ENV["COMPARISON_SUITE"] == "parity"
  end
end
abort "Scimable must not be loaded in Scimitar witness" if defined?(Scimable) || Gem.loaded_specs.key?("scimable")
