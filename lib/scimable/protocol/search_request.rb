# frozen_string_literal: true

require_relative "attribute_projection"

module Scimable
  module Protocol
    # Convert the bounded JSON SearchRequest into the same query representation as GET.
    module SearchRequest
      SCHEMA = "urn:ietf:params:scim:api:messages:2.0:SearchRequest"
      PARAMETERS = %w[schemas filter startIndex count attributes excludedAttributes].freeze

      module_function

      def normalize(body, sort = false, cursor = false)
        GroupWire.keys(body, PARAMETERS + (sort ? %w[sortBy sortOrder] : []) + (cursor ? %w[cursor] : []))
        GroupWire.fail_wire("Invalid SearchRequest schema", "invalidSyntax") unless body["schemas"] == [SCHEMA]
        body.except("schemas").each_with_object({}) do |(key, value), result|
          result[key] = case key
          when "startIndex", "count"
            GroupWire.fail_wire("Invalid pagination", "invalidValue") unless value.is_a?(Integer) && value.abs <= 999_999_999
            value.to_s
          when "attributes", "excludedAttributes"
            unless value.is_a?(Array) && value.size.between?(1, AttributeProjection::MAX_PATHS) &&
                value.all? { |path| path.is_a?(String) && !path.include?(",") && !path.strip.empty? && path.bytesize <= AttributeProjection::MAX_PATH }
              GroupWire.fail_wire("Invalid projection", "invalidValue")
            end
            value.join(",")
          when "cursor"
            GroupWire.fail_wire("Invalid cursor", "invalidCursor") unless value.is_a?(String) && value.bytesize <= 1024
            value
          when "sortBy", "sortOrder"
            GroupWire.fail_wire("Invalid sort", "invalidValue") unless value.is_a?(String) && value.bytesize <= 128
            value
          when "filter"
            GroupWire.fail_wire("Invalid filter", "invalidFilter") unless value.is_a?(String) && value.bytesize <= 2048
            value
          end
        end.tap do |query|
          if query.key?("attributes") && query.key?("excludedAttributes")
            GroupWire.fail_wire("Conflicting projection parameters", "invalidValue")
          end
        end
      end
    end
  end
end
