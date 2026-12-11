# frozen_string_literal: true

require_relative "group_wire"
require_relative "filter_evaluator"

module Scimable
  module Protocol
    module Patch
      SCHEMA = GroupWire::PATCH
      MAX_OPERATIONS = 100
      MAX_DEPTH = 16
      MAX_VALUE_NODES = 10_000
      Path = Data.define(:resolution, :selector)
      ExtensionPath = Data.define(:schema_id)
      Operation = Data.define(:verb, :path, :value)
      # A prepared ordered command list, not an applied resource diff.
      ChangeSet = Data.define(:operations)

      def self.invalid!(type = "invalidPath")
        raise WireError.new("Invalid PATCH #{type == 'invalidPath' ? 'path' : 'document'}", scim_type: type)
      end

      class PathParser
        def initialize(registry:, resource_type:)
          @registry = registry
          @resource_type = resource_type
          @compiler = Filter::Compiler.new(registry: registry, resource_type: resource_type)
        end

        def parse(input)
          Patch.invalid! unless input.is_a?(String) && input.bytesize.between?(1, AttributeResolver::MAX_PATH_BYTES)
          text = input.dup.force_encoding(Encoding::UTF_8)
          Patch.invalid! unless text.valid_encoding?
          unless text.include?("[")
            extension = @registry.resource_types.fetch(@resource_type).fetch(:schemaExtensions, []).find do |item|
              text.ascii_only? && item.fetch(:schema).casecmp?(text)
            end
            return ExtensionPath.new(extension.fetch(:schema)) if extension
            return Path.new(resolve(text), nil)
          end

          scanner = StringScanner.new(text)
          base = scanner.scan(/[^\[\]]+/)
          Patch.invalid! unless base && scanner.scan(/\[/)
          # Consume JSON strings as units; brackets inside literals are not delimiters.
          start = scanner.pos
          until scanner.eos? || scanner.peek(1) == "]"
            Patch.invalid! unless scanner.scan(Filter::Lexer::STRING) || scanner.scan(/[^"\[\]]+/)
          end
          predicate = text.byteslice(start...scanner.pos)
          Patch.invalid! unless scanner.scan(/\]/)
          suffix = scanner.rest
          Patch.invalid! unless suffix.empty? || /\A\.#{Filter::Parser::NAME}\z/i.match?(suffix)
          parent = resolve(base)
          Patch.invalid! unless parent.segments.size == 1 && parent.attribute[:type] == "complex" && parent.attribute[:multiValued]
          bound = @compiler.compile("#{base}[#{predicate}]").expression
          Patch.invalid! unless bound.instance_of?(Filter::ValuePath)
          target = suffix.empty? ? parent : resolve("#{base}#{suffix}")
          Path.new(target, Filter::Evaluator.new(bound.expression))
        rescue ArgumentError, KeyError, WireError
          Patch.invalid!
        end

        private

        def resolve(path)
          @registry.resolve_attribute(resource_type: @resource_type, path: path)
        end
      end

      # The wire decoder validates UTF-8 and exact duplicate JSON keys first.
      # Case-insensitive duplicates are rejected at every object level below.
      class Parser
        def initialize(registry:, resource_type:)
          @paths = PathParser.new(registry: registry, resource_type: resource_type)
        end

        def parse(raw)
          document = GroupWire.decode(raw)
          document = fields(document, %w[schemas operations])
          Patch.invalid!("invalidSyntax") unless document["schemas"] == [SCHEMA]
          operations = document["operations"]
          Patch.invalid!("invalidSyntax") unless operations.is_a?(Array) && operations.size.between?(1, MAX_OPERATIONS)
          budget = [MAX_VALUE_NODES]
          ChangeSet.new(operations.map { |operation| prepare(operation, budget) }.freeze)
        end

        private

        def fields(object, allowed)
          Patch.invalid!("invalidSyntax") unless object.is_a?(Hash)
          result = {}
          object.each do |key, value|
            name = key.downcase
            Patch.invalid!("invalidSyntax") unless allowed.include?(name) && !result.key?(name)
            result[name] = value
          end
          result
        end

        def prepare(input, budget)
          operation = fields(input, %w[op path value])
          verb = operation["op"]
          Patch.invalid!("invalidSyntax") unless verb.is_a?(String) && %w[add replace remove].include?(verb.downcase)
          verb = verb.downcase.to_sym
          if verb == :remove
            Patch.invalid! unless operation.key?("path")
            # This strict prepared-command API does not accept value-based remove.
            Patch.invalid!("invalidSyntax") if operation.key?("value")
          else
            Patch.invalid!("invalidValue") unless operation.key?("value")
          end
          path = @paths.parse(operation["path"]) if operation.key?("path")
          if path.nil? && (!operation["value"].is_a?(Hash) || operation["value"].empty?)
            Patch.invalid!("invalidValue")
          end
          Operation.new(verb, path, immutable_value(operation["value"], budget, 0))
        end

        def immutable_value(value, budget, depth)
          budget[0] -= 1
          Patch.invalid!("invalidValue") if budget[0].negative? || depth > MAX_DEPTH
          case value
          when Hash
            seen = {}
            value.to_h do |key, item|
              folded = key.downcase
              Patch.invalid!("invalidValue") if seen[folded]
              seen[folded] = true
              [key.dup.freeze, immutable_value(item, budget, depth + 1)]
            end.freeze
          when Array
            value.map { |item| immutable_value(item, budget, depth + 1) }.freeze
          when String then value.dup.freeze
          when Float
            Patch.invalid!("invalidValue") unless value.finite?
            value
          when Integer, TrueClass, FalseClass, NilClass then value
          else Patch.invalid!("invalidValue")
          end
        end
      end
    end
  end
end
