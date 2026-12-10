# frozen_string_literal: true

module Scimable
  module Protocol
    # Resolves descriptor paths only. This is not a filter or PATCH parser.
    class AttributeResolver
      NAME = /\A(?:[A-Za-z][A-Za-z0-9_-]*|\$ref)\z/i
      MAX_PATH_BYTES = 2048
      Resolution = Data.define(:schema_id, :segments, :descriptors) do
        def attribute = descriptors.last
        def qualified_path = "#{schema_id}:#{segments.join('.')}"
      end

      def initialize(registry)
        @registry = registry
      end

      def resolve(resource_type:, path:)
        unless path.is_a?(String) && path.ascii_only? && path.bytesize.between?(1, MAX_PATH_BYTES)
          raise ArgumentError, "Invalid attribute path"
        end
        resource = @registry.resource_types.fetch(resource_type) { raise ArgumentError, "Unknown resource type" }
        core = resource.fetch(:schema)
        allowed = [core] + resource.fetch(:schemaExtensions, []).map { |extension| extension.fetch(:schema) }
        schema_id, suffix = namespace(path, core, allowed)
        parts = suffix.split(".", -1)
        unless parts.size.between?(1, 2) && parts.all? { |name| NAME.match?(name) }
          raise ArgumentError, "Invalid attribute path"
        end
        attributes = @registry.schemas.fetch(schema_id).fetch(:attributes)
        attributes = attributes + @registry.common_attributes(resource_type: resource_type) if schema_id == core
        descriptors = parts.map do |name|
          descriptor = attributes.find { |candidate| candidate.fetch(:name).casecmp?(name) }
          raise ArgumentError, "Unknown attribute path" unless descriptor
          attributes = descriptor.fetch(:subAttributes, [])
          descriptor
        end.freeze
        Resolution.new(schema_id, descriptors.map { |descriptor| descriptor.fetch(:name) }.freeze, descriptors)
      end

      private

      def namespace(path, core, allowed)
        return [core, path] unless path.include?(":")

        # Prefer the longest registered namespace, not a colon split or global lookup.
        id = allowed.sort_by { |candidate| -candidate.bytesize }.find do |candidate|
          path[0, candidate.length + 1]&.casecmp?("#{candidate}:")
        end
        raise ArgumentError, "Unknown schema namespace" unless id
        [id, path[(id.length + 1)..]]
      end
    end
  end
end
