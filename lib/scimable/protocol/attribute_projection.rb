# frozen_string_literal: true

require_relative "group_wire"

module Scimable
  module Protocol
    # Apply response-only projection to an already validated, public SCIM document.
    # Host-only fields must never be passed to this class.
    class AttributeProjection
      PARAMETERS = %w[attributes excludedAttributes].freeze
      ALWAYS = %w[id schemas].freeze
      PATH = /\A(?:[a-zA-Z][a-zA-Z0-9_-]*|\$ref)(?:\.(?:[a-zA-Z][a-zA-Z0-9_-]*|\$ref))*\z/
      URN = /\Aurn:[a-zA-Z0-9_.:-]+\z/i
      MAX_PATHS = 100
      MAX_PATH = 2048

      def initialize(query, core_schema:, extensions: [])
        included, excluded = query.values_at(*PARAMETERS)
        if query.key?("attributes") && query.key?("excludedAttributes")
          GroupWire.fail_wire("Conflicting projection parameters", "invalidValue")
        end
        @mode = query.key?("attributes") ? :include : (query.key?("excludedAttributes") ? :exclude : nil)
        return unless @mode
        @paths = parse(@mode == :include ? included : excluded, core_schema, extensions)
      end

      def call(document)
        return document unless @mode

        document.each_with_object({}) do |(key, value), result|
          name = key.to_s.downcase
          if ALWAYS.include?(name)
            result[key] = value
            next
          end
          paths = @paths.filter_map { |path| path.drop(1) if path.first == name }
          keep, projected = project(value, paths)
          result[key] = projected if keep
        end
      end

      private

      def parse(raw, core_schema, extensions)
        unless raw.is_a?(String) && raw.valid_encoding? && raw.bytesize <= 8192
          GroupWire.fail_wire("Invalid projection", "invalidValue")
        end
        paths = raw.split(",", -1).map(&:strip)
        unless paths.size.between?(1, MAX_PATHS) && paths.all? { |path| path.bytesize.between?(1, MAX_PATH) }
          GroupWire.fail_wire("Invalid projection", "invalidValue")
        end
        paths.filter_map do |path|
          normalized = path.downcase
          core = core_schema.downcase + ":"
          extension = extensions.find { |urn| normalized == urn.downcase || normalized.start_with?(urn.downcase + ":") }
          if normalized.start_with?(core)
            attribute_path(path[core.length..])
          elsif extension
            urn = extension.downcase
            normalized == urn ? [urn] : [urn, *attribute_path(path[(urn.length + 1)..])]
          elsif URN.match?(path)
            # An unrecognized schema cannot expose any part of the resource.
            nil
          else
            attribute_path(path)
          end
        end
      end

      def attribute_path(path)
        GroupWire.fail_wire("Invalid attribute path", "invalidValue") unless PATH.match?(path)
        path.downcase.split(".")
      end

      def project(value, paths)
        return [@mode == :include, value] if paths.any?(&:empty?)
        return [@mode == :exclude, value] if paths.empty?

        case value
        when Hash
          result = value.each_with_object({}) do |(key, child), hash|
            matching = paths.filter_map { |path| path.drop(1) if path.first == key.to_s.downcase }
            keep, projected = project(child, matching)
            hash[key] = projected if keep
          end
          [!result.empty?, result]
        when Array
          result = value.filter_map do |child|
            keep, projected = project(child, paths)
            projected if keep
          end
          [!result.empty?, result]
        else
          [@mode == :exclude, value]
        end
      end
    end
  end
end
