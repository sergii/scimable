# frozen_string_literal: true

module Scimable
  module Rack
    # Static mount capabilities, not a principal-specific authorization result.
    # A protocol helper or reference adapter cannot enable an HTTP feature.
    class Capabilities
      attr_reader :resource_types, :equality_filter_attributes, :generic_filter_resource_types, :generic_patch_resource_types

      def initialize(users:, groups:)
        filters = {}
        filters["User"] = equality_fields("userName", users) if users
        filters["Group"] = equality_fields("displayName", groups) if groups
        raise ArgumentError, "No resource capabilities" if filters.empty?

        @equality_filter_attributes = filters.freeze
        @resource_types = filters.keys.freeze
        @generic_filter_resource_types = { "User" => users, "Group" => groups }.select { |_, options| options && options[:generic_filter_adapter].equal?(true) }.keys.freeze
        @generic_patch_resource_types = { "User" => users, "Group" => groups }.select { |_, options| options && options[:generic_patch_adapter].equal?(true) }.keys.freeze
        mounts = [users, groups].compact
        @versioned = mounts.all? { |v| v[:versioned].equal?(true) }
        @sorting = mounts.all? { |v| v[:sorting].equal?(true) }
        timeouts = mounts.map { |v| v[:cursor_timeout] }
        @cursor_timeout = timeouts.min if timeouts.all? { |v| v.is_a?(Integer) }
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

      private

      def equality_fields(primary, options)
        fields = [primary]
        fields << "externalId" if options.fetch(:external_ids).equal?(true)
        fields.freeze
      end
    end
  end
end
