# frozen_string_literal: true

module Scimable
  module Rack
    # Static mount capabilities, not a principal-specific authorization result.
    # A protocol helper or reference adapter cannot enable an HTTP feature.
    class Capabilities
      attr_reader :resource_types, :equality_filter_attributes, :generic_filter_resource_types, :generic_patch_resource_types

      def initialize(users:, groups:, bulk_enabled: false, custom: {})
        raise ArgumentError, "Invalid Bulk capability" unless [true, false].include?(bulk_enabled)
        @bulk_enabled = bulk_enabled
        filters = {}
        filters["User"] = equality_fields("userName", users) if users
        filters["Group"] = equality_fields("displayName", groups) if groups
        custom.each_key { |name| filters[name] = [].freeze }
        raise ArgumentError, "No resource capabilities" if filters.empty?

        @equality_filter_attributes = filters.freeze
        @resource_types = filters.keys.freeze
        @generic_filter_resource_types = { "User" => users, "Group" => groups }.merge(custom).select { |_, options| options && options[:generic_filter_adapter].equal?(true) }.keys.freeze
        @generic_patch_resource_types = { "User" => users, "Group" => groups }.merge(custom).select { |_, options| options && options[:generic_patch_adapter].equal?(true) }.keys.freeze
        mounts = { "User" => users, "Group" => groups }.merge(custom).compact
        @optional_active = users && users[:allow_unassigned_active].equal?(true)
        @versioned_resources = mounts.select { |_, v| v[:versioned].equal?(true) }.keys.freeze
        @sorting_resources = mounts.select { |_, v| v[:sorting].equal?(true) }.keys.freeze
        @cursor_timeouts = mounts.filter_map { |name, v| [name, v[:cursor_timeout]] if v[:cursor_timeout].is_a?(Integer) }.to_h.freeze
        @versioned = @versioned_resources == @resource_types
        @sorting = @sorting_resources == @resource_types
        @cursor_timeout = @cursor_timeouts.values.min if @cursor_timeouts.keys == @resource_types
        freeze
      end

      # Optional filter adapters are bounded host integrations, not a claim of
      # general HTTP conformance. Keep feature flags conservative.
      def service_provider_features
        {
          patch: { supported: false }, filter: { supported: false, maxResults: 0 },
          bulk: { supported: false, maxOperations: 0, maxPayloadSize: 0 },
          changePassword: { supported: false }, sort: { supported: @sorting }, etag: { supported: @versioned }
        }.tap do |features|
          if @cursor_timeout
            features[:pagination] = { cursor: true, index: true, defaultPaginationMethod: "index", defaultPageSize: 100, maxPageSize: 100, cursorTimeout: @cursor_timeout }
          end
        end
      end

      # Host diagnostics only: configuration is not independent verification.
      # Return detached metadata; never expose credentials or adapter objects.
      # Bounded PATCH/filter paths exist even without a generic adapter.
      def feature_status
        wire = service_provider_features
        {
          patch: { implementation: :bounded, enabled_resources: @resource_types.dup,
            generic_adapter_resources: @generic_patch_resource_types.dup,
            resource_contracts: resource_contracts(@generic_patch_resource_types),
            advertised: wire.dig(:patch, :supported) },
          filter: { implementation: :bounded, enabled_resources: @resource_types.dup,
            generic_adapter_resources: @generic_filter_resource_types.dup,
            equality_attributes: @equality_filter_attributes.transform_values(&:dup),
            resource_contracts: resource_contracts(@generic_filter_resource_types),
            advertised: wire.dig(:filter, :supported) },
          root_search: { implementation: :bounded, enabled_resources: @resource_types.dup,
            methods: %w[GET POST], filters: ["id pr", 'meta.resourceType eq "<registered resource type>"'],
            advertised: false },
          active_assignment: { implementation: :bounded, enabled_resources: @resource_types.include?("User") ? ["User"] : [],
            contract: @resource_types.include?("User") ? (@optional_active ? :optional_boolean : :required_boolean) : :not_mounted,
            advertised: false },
          bulk: { implementation: :experimental, enabled: @bulk_enabled, advertised: wire.dig(:bulk, :supported) },
          change_password: { implementation: :not_implemented, enabled: false, advertised: wire.dig(:changePassword, :supported) },
          sort: { implementation: :bounded, enabled_resources: @sorting_resources.dup, advertised: wire.dig(:sort, :supported) },
          etag: { implementation: :bounded, enabled_resources: @versioned_resources.dup, advertised: wire.dig(:etag, :supported) },
          cursor: { implementation: :bounded, enabled_resources: @cursor_timeouts.keys,
            resource_timeouts: @cursor_timeouts.dup, advertised: wire.dig(:pagination, :cursor).equal?(true) }
        }.transform_values { |status| status.merge(verification: :not_attested) }
      end

      private

      def resource_contracts(generic_resources)
        @resource_types.to_h { |name| [name, generic_resources.include?(name) ? :generic_adapter_bounded : :native_bounded] }
      end

      def equality_fields(primary, options)
        fields = [primary]
        fields << "externalId" if options.fetch(:external_ids).equal?(true)
        fields.freeze
      end
    end
  end
end
