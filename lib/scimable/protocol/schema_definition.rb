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

    # Native ResourceType metadata builder. Register the result with actual
    # schemas in SchemaRegistry; this never creates or advertises an HTTP route.
    class ResourceTypeDefinition
      SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:ResourceType"
      URN = /\Aurn:[A-Za-z0-9][A-Za-z0-9-]*:[A-Za-z0-9._:%-]+\z/i
      ENDPOINT = /\A\/[A-Za-z][A-Za-z0-9_-]*\z/

      def self.define(id:, schema:, endpoint:, extensions: [], name: id)
        unless id.is_a?(String) && id.ascii_only? && id.bytesize.between?(1, 128) && AttributeResolver::NAME.match?(id) &&
            name.is_a?(String) && name.valid_encoding? && !name.empty? && name.bytesize <= 1024 &&
            valid_urn?(schema) && endpoint.is_a?(String) && endpoint.ascii_only? && endpoint.bytesize <= 1024 && ENDPOINT.match?(endpoint) &&
            extensions.is_a?(Array) && extensions.size <= 32
          raise ArgumentError, "Invalid resource type definition"
        end
        seen = [schema.downcase]
        attached = extensions.map do |extension|
          unless extension.is_a?(Hash) && (extension.keys - %i[schema required]).empty? && valid_urn?(extension[:schema]) &&
              [true, false].include?(extension.fetch(:required, false)) && !seen.include?(extension[:schema].downcase)
            raise ArgumentError, "Invalid resource type extension"
          end
          seen << extension[:schema].downcase
          { schema: extension[:schema].dup.freeze, required: extension.fetch(:required, false) }.freeze
        end.freeze
        { schemas: [SCHEMA].freeze, id: id.dup.freeze, name: name.dup.freeze,
          endpoint: endpoint.dup.freeze, schema: schema.dup.freeze, schemaExtensions: attached }.freeze
      end

      def self.valid_urn?(value)
        value.is_a?(String) && value.ascii_only? && value.bytesize <= 1024 && URN.match?(value)
      end
      private_class_method :valid_urn?
    end
  end
end
