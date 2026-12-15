# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "tmpdir"
require "fileutils"
require "securerandom"
require_relative "../../examples/crmable/rails/application"
require "rails/generators"
require "generators/scimable/install/install_generator"
require "scimable/version"
require "scimable/protocol/cursor"
require_relative "database"

module ComparisonHost
  ROOT = "/scim/v2"
  DB = Dir.mktmpdir("r4-scimable-")
  ComparisonDatabase.connect!("sqlite3:#{DB}/comparison.sqlite3")
  ActiveRecord::Migration.verbose = false
  Dir.mktmpdir do |destination|
    Scimable::Generators::InstallGenerator.start([], destination_root: destination)
    load Dir.glob("#{destination}/db/migrate/*_install_scimable.rb").fetch(0)
    InstallScimable.new.migrate(:up)
  end
  if ENV["COMPARISON_SUITE"] == "parity"
    ActiveRecord::Base.connection_pool.with_connection do |db|
      db.create_table :scim_devices do |t|
        t.string :tenant_key, null: false
        t.string :directory_key, null: false
        t.string :scim_id, null: false
        t.json :scim_document, null: false, default: {}
      end
      db.add_index :scim_devices, %i[tenant_key directory_key scim_id], unique: true
      db.add_foreign_key :scim_devices, :scim_directories, column: %i[tenant_key directory_key], primary_key: %i[tenant_key directory_key]
      db.add_column :scim_users, :scim_created_at, :datetime, null: false
      db.add_column :scim_users, :scim_modified_at, :datetime, null: false
      db.add_column :scim_users, :external_id, :string
      db.add_column :scim_users, :scim_profile, :json, null: false, default: {}
      db.add_column :scim_users, :scim_enterprise, :json, null: false, default: {}
      db.add_column :scim_users, :scim_manager_id, :string
      db.add_column :scim_users, :scim_extensions, :json, null: false, default: {}
      db.add_foreign_key :scim_users, :scim_users, column: %i[tenant_key directory_key scim_manager_id], primary_key: %i[tenant_key directory_key scim_id]
    end
  end
  class Device < ActiveRecord::Base
    self.table_name = "scim_devices"
  end

  SCOPES = %w[a b].to_h { |key| [key, Scimable::Scope.new(tenant_key: key, directory_key: "one")] }.freeze
  AUTH = Scimable::Authentication.new(verify: ->(token) {
    scope = SCOPES[token]
    Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token, compatibility_profile: :okta) if scope
  })
  CRMable::Application.initialize!
  CONFIG = if ENV["COMPARISON_PROFILE"] == "embedded"
    # Controlled baseline: same physical schema, different mapping declaration.
    # Actual non-SCIM business tables are covered by embedded_mode_test.
    mapping = Scimable::RailsIntegration::EmbeddedMapping
    options = { id: :scim_id, folded_label: :name_key, ownership: :directory_assignment, delete: :destroy_assignment }
    Scimable::RailsIntegration.configure(integration_mode: :embedded, authentication: AUTH,
      authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: CRMable::Membership, deprovision_guard: ->(**) { true }) do |c|
      c.embedded_resource mapping.define(:user, model: CRMable::User, **options) { |m|
        m.attribute :userName, maps_to: :user_name
        m.attribute :active, maps_to: :active
      }
      c.embedded_resource mapping.define(:group, model: CRMable::Group, **options) { |m|
        m.attribute :displayName, maps_to: :display_name
      }
    end
  elsif ENV["COMPARISON_SUITE"] == "extended"
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: CRMable::Membership, scale: true,
      cursor_codec: Scimable::Protocol::Cursor.new(key: "r4-comparison-key".ljust(32, "x"), ttl: 120), authorize_bulk: ->(**) { true }) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end
  elsif ENV["COMPARISON_SUITE"] == "parity"
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: CRMable::Membership) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active,
        external_id: :external_id, profile: :scim_profile, enterprise: :scim_enterprise, manager_id: :scim_manager_id,
        document_filter_limit: 100, extensions: :scim_extensions, extension_schemas: [Scimable::Protocol::SchemaDefinition.define(id: "urn:example:scim:schemas:extension:badge:2.0:User", name: "BadgeUser") { |schema| schema.attribute("badgeCode") }]
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
      c.lifecycle :users, created: :scim_created_at, modified: :scim_modified_at,
        map_write: ->(operation:, profile:, **) {
          operation == :create && profile["title"] == "Verify me" ? profile.merge("title" => "Host verified") : profile
        }
      c.custom_resource "Device", endpoint: "/Devices", model: Device,
        schema: Scimable::Protocol::SchemaDefinition.define(id: "urn:example:scim:schemas:core:2.0:Device", name: "Device") { |s| s.attribute("displayName", required: true) }
    end
  else
    CRMable.configure(authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true })
  end
  APP = CONFIG.build(mount_path: ROOT)
  CRMable::Application.routes.draw { mount APP, at: ROOT }

  def self.app = CRMable::Application
  def self.version = Scimable::VERSION
  def self.reset
    Device.delete_all if ENV["COMPARISON_SUITE"] == "parity"
    [CRMable::Membership, CRMable::Group, CRMable::User, CRMable::Directory].each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
  end
  at_exit do
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.remove_entry(DB)
  end
end
