# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimaenaga"
require_relative "database"

class ComparisonApplication < Rails::Application
  config.root = File.expand_path("../scimitar", __dir__)
  config.load_defaults 8.1
  config.eager_load = false
  config.secret_key_base = "synthetic-scimaenaga-comparison-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_dispatch.show_exceptions = :all
  config.active_record.maintain_test_schema = false
end
ComparisonApplication.initialize!
# SCIM media type uses the standard Rails JSON decoder, not a SCIM rewrite.
Mime::Type.register("application/scim+json", :scim) unless Mime::Type.lookup_by_extension(:scim)
ActionDispatch::Request.parameter_parsers = ActionDispatch::Request.parameter_parsers.merge(scim: ActionDispatch::Request.parameter_parsers.fetch(:json))
ComparisonDatabase.connect!({ adapter: "sqlite3", database: ":memory:" })
ActiveRecord::Schema.verbose = false
ActiveRecord::Schema.define do
  create_table :comparison_companies do |t|
    t.string :scope_key, null: false
    t.string :api_token
  end
  add_index :comparison_companies, :scope_key, unique: true
  create_table :comparison_users do |t|
    t.references :comparison_company, null: false, foreign_key: true
    t.string :user_name, null: false
    t.boolean :active, null: false, default: true
    t.timestamps
  end
  add_index :comparison_users, %i[comparison_company_id user_name], unique: true, name: "comparison_scoped_user"
  create_table :comparison_groups do |t|
    t.references :comparison_company, null: false, foreign_key: true
    t.string :display_name, null: false
    t.timestamps
  end
  create_table :comparison_groups_users, id: false do |t|
    t.references :comparison_group, null: false, foreign_key: true
    t.references :comparison_user, null: false, foreign_key: true
  end
  add_index :comparison_groups_users, %i[comparison_group_id comparison_user_id], unique: true, name: "comparison_membership_unique"
end

class ComparisonCompany < ActiveRecord::Base
  has_many :users, class_name: "ComparisonUser", foreign_key: :comparison_company_id
  has_many :groups, class_name: "ComparisonGroup", foreign_key: :comparison_company_id
end

class ComparisonUser < ActiveRecord::Base
  belongs_to :comparison_company
  has_and_belongs_to_many :groups, class_name: "ComparisonGroup", join_table: :comparison_groups_users,
    foreign_key: :comparison_user_id, association_foreign_key: :comparison_group_id
  validates :user_name, presence: true, uniqueness: { scope: :comparison_company_id }
  def scim_id = id.to_s
end

class ComparisonGroup < ActiveRecord::Base
  belongs_to :comparison_company
  has_and_belongs_to_many :users, class_name: "ComparisonUser", join_table: :comparison_groups_users,
    foreign_key: :comparison_group_id, association_foreign_key: :comparison_user_id
  validates :display_name, presence: true
  def scim_id = id.to_s
end

Scimaenaga.configure do |config|
  config.basic_auth_model = "ComparisonCompany"
  config.basic_auth_model_searchable_attribute = :scope_key
  config.basic_auth_model_authenticatable_attribute = :api_token
  config.signing_algorithm = "HS256"
  config.signing_secret = SecureRandom.hex(32)
  config.scim_users_model = "ComparisonUser"
  config.scim_users_scope = :users
  config.scim_groups_model = "ComparisonGroup"
  config.scim_groups_scope = :groups
  config.scim_user_prevent_update_on_create = true
  config.user_destroy_method = :destroy!
  config.group_destroy_method = :destroy!
  config.mutable_user_attributes = %i[user_name active]
  config.mutable_user_attributes_schema = { userName: :user_name, active: :active }
  config.queryable_user_attributes = { userName: :user_name, active: :active, id: :id }
  config.user_schema = { schemas: ["urn:ietf:params:scim:schemas:core:2.0:User"], id: :scim_id, userName: :user_name, active: :active, groups: :groups }
  config.user_abbreviated_schema = { value: :scim_id }
  config.mutable_group_attributes = [:display_name]
  config.mutable_group_attributes_schema = { displayName: :display_name }
  config.queryable_group_attributes = { displayName: :display_name, id: :id }
  config.group_member_relation_attribute = :user_ids
  config.group_member_relation_schema = { value: :user_ids }
  config.group_schema = { schemas: ["urn:ietf:params:scim:schemas:core:2.0:Group"], id: :scim_id, displayName: :display_name, members: :users }
  config.group_abbreviated_schema = { value: :scim_id, display: :display_name }
end
ComparisonApplication.routes.draw { mount Scimaenaga::Engine => "/" }

module ComparisonHost
  def self.app = ComparisonApplication
  def self.version = Gem.loaded_specs.fetch("scimaenaga").version.to_s
  # Logical test principals receive real gem-issued tokens. Invalid values remain invalid.
  def self.credential(token) = @tokens.fetch(token, token)
  def self.reset
    ActiveRecord::Base.connection_pool.with_connection { |db| db.execute("DELETE FROM comparison_groups_users") }
    ComparisonGroup.delete_all
    ComparisonUser.delete_all
    ComparisonCompany.delete_all
    @tokens = %w[a b].to_h do |key|
      company = ComparisonCompany.create!(scope_key: key)
      token = Scimaenaga::Encoder.encode(company)
      company.update!(api_token: token)
      [key, token]
    end
  end
end
abort "Independent witness loaded another provider" if defined?(Scimable) || defined?(Scimitar)
