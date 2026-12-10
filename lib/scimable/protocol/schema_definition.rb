# frozen_string_literal: true

require_relative "schema_registry"
require_relative "attribute_resolver"

module Scimable
  module Protocol
    # Declarative metadata builder. Does not register routes or grant permissions.
    class SchemaDefinition
      SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:Schema"
      MUTABILITIES = %w[readOnly readWrite immutable writeOnly].freeze
      RETURNED = %w[always never default request].freeze
      UNIQUENESS = %w[none server global].freeze

      def self.define(id:, name:, description: nil)
        unless id.is_a?(String) && id.ascii_only? && id.bytesize <= 1024 && /\Aurn:[A-Za-z0-9][A-Za-z0-9-]*:[A-Za-z0-9._:%-]+\z/i.match?(id) &&
            name.is_a?(String) && !name.empty? && (description.nil? || description.is_a?(String))
          raise ArgumentError, "Invalid schema definition"
        end
        builder = new
        yield builder
        descriptor = { schemas: [SCHEMA], id: id, name: name, attributes: builder.attributes }
        descriptor[:description] = description unless description.nil?
        SchemaRegistry.new(schemas: [descriptor], resource_types: []).schemas.fetch(id)
      end

      attr_reader :attributes

      def initialize(nested: false)
        @attributes = []
        @nested = nested
      end

      def attribute(name, type: "string", multi_valued: false, required: false, mutability: "readWrite", returned: "default", uniqueness: "none", case_exact: nil, description: nil, &block)
        unless name.is_a?(String) && AttributeResolver::NAME.match?(name) && SchemaRegistry::TYPES.include?(type) &&
            [multi_valued, required].all? { |value| value.equal?(true) || value.equal?(false) } &&
            MUTABILITIES.include?(mutability) && RETURNED.include?(returned) && UNIQUENESS.include?(uniqueness) &&
            (case_exact.nil? || (type == "string" && [true, false].include?(case_exact))) &&
            (description.nil? || description.is_a?(String)) &&
            (type == "complex" ? block && !@nested : !block)
          raise ArgumentError, "Invalid attribute definition"
        end
        descriptor = { name: name, type: type, multiValued: multi_valued, required: required,
          mutability: mutability, returned: returned, uniqueness: uniqueness }
        descriptor[:caseExact] = case_exact.nil? ? false : case_exact if type == "string"
        descriptor[:description] = description unless description.nil?
        if block
          nested = self.class.new(nested: true)
          block.call(nested)
          raise ArgumentError, "Complex attribute requires subattributes" if nested.attributes.empty?
          descriptor[:subAttributes] = nested.attributes
        end
        @attributes << descriptor
        self
      end
    end
  end
end
