# frozen_string_literal: true

module Scimable
  module Rack
    # Static mount capabilities, not a principal-specific authorization result.
    # A protocol helper or reference adapter cannot enable an HTTP feature.
    class Capabilities
      attr_reader :resource_types, :equality_filter_attributes

      def initialize(users:, groups:)
        filters = {}
        filters["User"] = equality_fields("userName", users) if users
        filters["Group"] = equality_fields("displayName", groups) if groups
        raise ArgumentError, "No resource capabilities" if filters.empty?

        @equality_filter_attributes = filters.freeze
        @resource_types = filters.keys.freeze
        freeze
      end

      # All mounted endpoints still use the bounded legacy wire contracts.
      # Enabling a general flag requires a different, verified HTTP contract.
      def service_provider_features
        {
          patch: { supported: false }, filter: { supported: false, maxResults: 0 },
          bulk: { supported: false, maxOperations: 0, maxPayloadSize: 0 },
          changePassword: { supported: false }, sort: { supported: false }, etag: { supported: false }
        }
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
