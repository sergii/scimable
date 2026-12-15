# frozen_string_literal: true

require "json"
require_relative "schema_definition"
require_relative "value_validator"
require_relative "user_profile_attributes"

module Scimable
  module Protocol
    # Explicitly bounded executable extension descriptors. The metadata DSL
    # accepts more characteristics than this JSON persistence contract.
    class CustomExtensions
      MAX_SCHEMAS = 16
      MAX_BYTES = 64 * 1024
      TYPES = %w[string boolean integer decimal dateTime binary complex].freeze
      attr_reader :schemas

      def initialize(schemas, allow_required: false)
        unless schemas.is_a?(Array) && schemas.size <= MAX_SCHEMAS
          raise ArgumentError, "Invalid custom extension schemas"
        end
        registry = SchemaRegistry.new(schemas: schemas, resource_types: [])
        @allow_required = allow_required.equal?(true)
        @schemas = registry.schemas.values.freeze
        @schemas.each do |schema|
          id = schema.fetch(:id)
          unless ResourceTypeDefinition::URN.match?(id) && id.bytesize <= 1024 &&
              !id.downcase.start_with?("urn:ietf:params:scim:schemas:") &&
              schema.fetch(:attributes).size.between?(1, 64)
            raise ArgumentError, "Invalid custom extension identifier or attributes"
          end
          schema.fetch(:attributes).each { |descriptor| verify_descriptor!(descriptor) }
        end
        freeze
      end

      def ids = @schemas.map { |schema| schema.fetch(:id) }
      def empty? = @schemas.empty?

      # Separate extension fields before the existing core wire validator.
      # Every extension object must have a matching schema membership entry.
      def split(body)
        return [body, {}] if empty?
        invalid! unless body.is_a?(Hash)
        schema_fields = body.keys.select { |key| key.is_a?(String) && key.casecmp?("schemas") }
        invalid! unless schema_fields.one?
        membership = body.fetch(schema_fields.first)
        invalid! unless membership.is_a?(Array) && membership.all? { |id| id.is_a?(String) }
        invalid! unless membership.map(&:downcase).uniq.size == membership.size
        custom = {}
        core = body.reject do |key, value|
          id = ids.find { |candidate| key.is_a?(String) && candidate.casecmp?(key) }
          next false unless id
          invalid! if custom.key?(id) || !membership.any? { |entry| entry.casecmp?(id) }
          custom[id] = value
          true
        end
        core[schema_fields.first] = membership.reject { |entry| ids.any? { |id| id.casecmp?(entry) } }
        membership.each do |entry|
          id = ids.find { |candidate| candidate.casecmp?(entry) }
          custom[id] = {} if id && !custom.key?(id)
        end
        [core, normalize(custom)]
      end

      # Canonical wire keys, no client-derived symbols, no unknown fields.
      # Null/unassigned attributes are omitted. Empty optional extensions vanish.
      def normalize(input)
        invalid! unless input.is_a?(Hash)
        fields = UserProfileAttributes.canonical(input, ids)
        result = {}
        fields.each do |id, value|
          next if value.nil?
          schema = @schemas.find { |entry| entry.fetch(:id) == id }
          object = canonical_object(value, schema.fetch(:attributes))
          result[id] = object unless object.empty?
        end
        invalid! if JSON.generate(result).bytesize > MAX_BYTES
        result
      end

      private

      def verify_descriptor!(descriptor, nested: false)
        unless TYPES.include?(descriptor.fetch(:type)) &&
            AttributeResolver::NAME.match?(descriptor.fetch(:name)) &&
            descriptor.fetch(:mutability, "readWrite") == "readWrite" &&
            descriptor.fetch(:returned, "default") == "default" &&
            descriptor.fetch(:uniqueness, "none") == "none" &&
            (@allow_required || !descriptor.fetch(:required, false)) &&
            [true, false].include?(descriptor.fetch(:multiValued, false)) &&
            (!nested || (!descriptor.fetch(:multiValued, false) && descriptor.fetch(:type) != "complex"))
          raise ArgumentError, "Unsupported executable extension characteristic"
        end
        if descriptor.fetch(:type) == "complex"
          children = descriptor.fetch(:subAttributes)
          raise ArgumentError, "Unsupported complex extension" unless children.size.between?(1, 64)
          children.each { |child| verify_descriptor!(child, nested: true) }
        end
      end

      def canonical_object(input, descriptors)
        fields = UserProfileAttributes.canonical(input, descriptors.map { |descriptor| descriptor.fetch(:name) })
        result = {}
        descriptors.each do |descriptor|
          name = descriptor.fetch(:name)
          value = fields[name]
          ValueValidator.validate!(descriptor: descriptor, value: value)
          next if ValueValidator.unassigned?(value, descriptor.fetch(:multiValued, false))
          if descriptor.fetch(:type) == "complex"
            children = descriptor.fetch(:subAttributes)
            value = descriptor.fetch(:multiValued, false) ? value.map { |item| canonical_object(item, children) } : canonical_object(value, children)
          end
          result[name] = value
        end
        result
      end

      def invalid!
        raise WireError.new("Invalid custom extension", scim_type: "invalidValue")
      end
    end
  end
end
