# frozen_string_literal: true

require_relative "attribute_resolver"

module Scimable
  module Protocol
    # Immutable registry of native SCIM discovery descriptors, not an adapter or
    # a validator of request payloads. Registration never enables a Rack route.
    class SchemaRegistry
      TYPES = %w[string boolean decimal integer dateTime reference complex binary].freeze
      attr_reader :schemas, :resource_types

      def initialize(schemas:, resource_types:)
        @schemas = index(schemas, 'Schema')
        @resource_types = index(resource_types, 'ResourceType')
        @schemas.each_value { |schema| validate_attributes(schema.fetch(:attributes)) }
        @resource_types.each_value do |resource|
          references = [resource.fetch(:schema)] + resource.fetch(:schemaExtensions, []).map { |extension| extension.fetch(:schema) }
          unless references.uniq.size == references.size && references.all? { |id| @schemas.key?(id) }
            raise ArgumentError, 'Unknown or duplicate resource schema'
          end
        end
        freeze
      end

      def schema_documents(root:)
        documents(@schemas, root, 'Schema', 'Schemas')
      end

      def resource_type_documents(root:)
        documents(@resource_types, root, 'ResourceType', 'ResourceTypes')
      end

      def resolve_attribute(resource_type:, path:)
        AttributeResolver.new(self).resolve(resource_type: resource_type, path: path)
      end

      private

      def index(entries, type)
        raise ArgumentError, 'Invalid registry entries' unless entries.is_a?(Array)
        result = {}
        seen = {}
        entries.each do |entry|
          unless entry.is_a?(Hash) && entry[:id].is_a?(String) && !entry[:id].empty? && entry[:name].is_a?(String) && !entry[:name].empty? &&
              entry[:schemas] == ["urn:ietf:params:scim:schemas:core:2.0:#{type}"] && !entry.key?(:meta)
            raise ArgumentError, 'Invalid discovery descriptor'
          end
          key = entry.fetch(:id).downcase
          raise ArgumentError, 'Duplicate descriptor identifier' if seen[key]
          seen[key] = true
          descriptor = immutable_copy(entry)
          result[descriptor.fetch(:id)] = descriptor
        end
        result.freeze
      end

      def validate_attributes(attributes)
        raise ArgumentError, 'Invalid schema attributes' unless attributes.is_a?(Array)
        seen = {}
        attributes.each do |attribute|
          unless attribute.is_a?(Hash) && attribute[:name].is_a?(String) && !attribute[:name].empty? && TYPES.include?(attribute[:type])
            raise ArgumentError, 'Invalid attribute descriptor'
          end
          key = attribute.fetch(:name).downcase
          raise ArgumentError, 'Duplicate attribute name' if seen[key]
          seen[key] = true
          if attribute.fetch(:type) == 'complex'
            validate_attributes(attribute.fetch(:subAttributes, []))
          elsif attribute.key?(:subAttributes)
            raise ArgumentError, 'Non-complex attribute has subattributes'
          end
        end
      end

      def immutable_copy(value)
        case value
        when Hash then value.to_h { |key, item| [immutable_copy(key), immutable_copy(item)] }.freeze
        when Array then value.map { |item| immutable_copy(item) }.freeze
        when String then value.dup.freeze
        when Symbol, Integer, TrueClass, FalseClass, NilClass then value
        else raise ArgumentError, 'Unsupported descriptor value'
        end
      end

      def documents(entries, root, type, path)
        entries.transform_values do |entry|
          entry.merge(meta: { resourceType: type, location: "#{root}/#{path}/#{entry.fetch(:id)}" })
        end
      end
    end
  end
end
