# frozen_string_literal: true

require "scimable/rails"
require "securerandom"
require "active_record"
require "scimable/protocol/arel_compiler"
require_relative "storage"
require_relative "embedded_mapping"
require_relative "embedded_storage"

module Scimable
  # Explicit opt-in. The historical Scimable::Rails Rack alias is unchanged.
  module RailsIntegration
    class Configuration
      attr_reader :storage, :integration_mode

      def initialize(authentication:, authorize:, authorize_discovery:, directory:, membership:, on_error: nil, deprovision_guard: nil, mutation_journal: nil, scale: false, cursor_codec: nil, authorize_bulk: nil, ignore_okta_create_password: false, integration_mode: :dedicated, immutable_profile_attributes: [], allow_unassigned_active: false)
        unless authentication.instance_of?(Authentication) && [authorize, authorize_discovery].all? { |p| p.respond_to?(:call) }
          raise ArgumentError, "Explicit authentication and authorization are required"
        end
        raise ArgumentError, "Unknown integration mode" unless %i[dedicated embedded].include?(integration_mode)
        if integration_mode == :embedded && !deprovision_guard.respond_to?(:call)
          raise ArgumentError, "Embedded mode requires an explicit deprovision guard"
        end
        unless [true, false].include?(allow_unassigned_active) && (!allow_unassigned_active || deprovision_guard.respond_to?(:call))
          raise ArgumentError, "Unassigned active requires explicit opt-in and deprovision guard"
        end
        @allow_unassigned_active = allow_unassigned_active
        @integration_mode = integration_mode
        unless immutable_profile_attributes.is_a?(Array) && immutable_profile_attributes.all? { |name| Protocol::UserProfileAttributes::STRINGS.include?(name) } && immutable_profile_attributes.uniq == immutable_profile_attributes
          raise ArgumentError, "Invalid immutable profile attributes"
        end
        @immutable_profile_attributes = immutable_profile_attributes.map { |name| name.dup.freeze }.freeze
        @authentication = authentication
        @authorize = authorize
        @authorize_discovery = authorize_discovery
        @directory = directory
        @membership = membership
        @on_error = on_error
        @deprovision_guard = deprovision_guard
        raise ArgumentError unless scale.equal?(true) || scale.equal?(false)
        @scale = scale
        @cursor_codec = cursor_codec
        @authorize_bulk = authorize_bulk
        raise ArgumentError unless [true, false].include?(ignore_okta_create_password)
        @ignore_okta_create_password = ignore_okta_create_password
        @mutation_journal = mutation_journal
        @resources = {}
        @custom_resources = {}
        @lifecycle = {}
      end

      # A model is trusted host code. Only these mapped fields are exposed.
      def resource(kind, model:, id: :scim_id, label:, folded_label:, active: nil, external_id: nil, profile: nil, enterprise: nil, manager_id: nil, extensions: nil, extension_schemas: [], document_filter_limit: nil)
        raise ArgumentError, "Use embedded_resource in embedded mode" unless integration_mode == :dedicated
        raise ArgumentError, "Duplicate resource" if @resources.key?(kind)
        @resources[kind] = Resource.new(kind: kind, model: model, id: id, label: label,
          folded_label: folded_label, active: active, external_id: external_id, profile: profile, enterprise: enterprise, manager_id: manager_id, extensions: extensions, extension_schemas: extension_schemas, document_filter_limit: document_filter_limit)
        self
      end

      def embedded_resource(mapping)
        raise ArgumentError, "Embedded mode required" unless integration_mode == :embedded
        mapping = mapping.scim_resource_mapping if mapping.is_a?(Class) && mapping.respond_to?(:scim_resource_mapping)
        raise ArgumentError, "Explicit embedded mapping required" unless mapping.instance_of?(EmbeddedMapping)
        kind = { user: :users, group: :groups }.fetch(mapping.kind)
        raise ArgumentError, "Duplicate resource" if @resources.key?(kind)
        @resources[kind] = Resource.new(kind: kind, model: mapping.model, **mapping.options)
        self
      end

      # Explicit host-owned table mapping for a custom SCIM resource.
      def custom_resource(name, endpoint:, schema:, model:, id: :scim_id, document: :scim_document, document_filter_limit: 100)
        raise ArgumentError, "Custom resource mapping requires dedicated mode" unless integration_mode == :dedicated
        contract = Protocol::CustomResource.new(name: name, endpoint: endpoint, schema: schema)
        raise ArgumentError, "Duplicate custom resource" if @custom_resources.key?(name)
        @custom_resources[name] = CustomResourceMapping.new(contract: contract, model: model, id: id,
          document: document, document_filter_limit: document_filter_limit)
        self
      end

      # Explicit per-resource lifecycle configuration, never a model callback.
      def lifecycle(kind, created: nil, modified: nil, map_write: nil, after_write: nil)
        raise ArgumentError, "Duplicate lifecycle configuration" if @lifecycle.key?(kind)
        @lifecycle[kind] = Lifecycle.new(created: created, modified: modified, map_write: map_write, after_write: after_write)
        self
      end

      def build(mount_path:, route_scope: nil)
        raise ArgumentError, "Invalid mount path" unless mount_path.is_a?(String) && /\A(?:\/[A-Za-z0-9_-][A-Za-z0-9_.~-]*)+\z/.match?(mount_path)
        raise ArgumentError, "Both User and Group mappings are required" unless %i[users groups].all? { |kind| @resources.key?(kind) }
        storage_class = integration_mode == :embedded ? EmbeddedStorage : Storage
        @storage = storage_class.new(directory: @directory, membership: @membership,
          users: @resources.fetch(:users), groups: @resources.fetch(:groups), deprovision_guard: @deprovision_guard, custom_resources: @custom_resources.values, lifecycle: @lifecycle, immutable_profile_attributes: @immutable_profile_attributes, allow_unassigned_active: @allow_unassigned_active)
        @storage.verify!
        @resources.freeze
        @custom_resources.freeze
        @lifecycle.freeze
        users = @storage.endpoint(:users, authorize: @authorize)
        groups = @storage.endpoint(:groups, authorize: @authorize)
        Rack::Application.new(authentication: @authentication, authorize_discovery: @authorize_discovery,
          users: users.merge(ignore_okta_create_password: @ignore_okta_create_password, groups_path: "#{mount_path}/Groups", mutation_journal: @mutation_journal, versioned: @scale, sorting: @scale, cursor_codec: @cursor_codec), groups: groups.merge(mutation_journal: @mutation_journal, versioned: @scale, sorting: @scale, cursor_codec: @cursor_codec),
          on_error: @on_error, route_scope: route_scope, authorize_bulk: @authorize_bulk,
          custom_resources: @custom_resources.keys.map { |name| @storage.custom_endpoint(name, authorize: @authorize, mutation_journal: @mutation_journal) })
      end
    end

    # Convention mapping for the generated dedicated tables. Explicit model
    # classes and all credential/policy collaborators remain host-owned.
    def self.dedicated(users:, groups:, **options)
      if options.key?(:integration_mode) && options[:integration_mode] != :dedicated
        raise ArgumentError, "Dedicated helper requires dedicated mode"
      end
      configure(**options, integration_mode: :dedicated) do |config|
        config.resource :users, model: users, label: :user_name, folded_label: :name_key, active: :active
        config.resource :groups, model: groups, label: :display_name, folded_label: :name_key
      end
    end

    def self.configure(**options)
      config = Configuration.new(**options)
      yield config
      config
    end
  end
end
