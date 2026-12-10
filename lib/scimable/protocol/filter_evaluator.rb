# frozen_string_literal: true

require_relative "filter"
require_relative "value_validator"
require_relative "schema_registry"

module Scimable
  module Protocol
    module Filter
      Access = Data.define(:keys, :descriptors)

      # Compile only parser-produced input. This is not an authorization policy.
      class Compiler
        ORDER = %i[gt ge lt le].freeze
        TEXT = %i[co sw ew].freeze

        def initialize(registry:, resource_type:)
          @registry = registry
          @resource_type = resource_type
          @core = registry.resource_types.fetch(resource_type).fetch(:schema)
        end

        def compile(input)
          Evaluator.new(bind(Parser.call(input)))
        rescue ArgumentError, KeyError
          Filter.invalid!
        end

        private

        def bind(node, parent = nil)
          case node
          when Logical then Logical.new(node.operator, node.operands.map { |child| bind(child, parent) }.freeze)
          when Negation then Negation.new(bind(node.expression, parent))
          when Presence then Presence.new(access(node.path, parent))
          when Comparison
            path = access(node.path, parent)
            descriptor = path.descriptors.last
            type = descriptor.fetch(:type)
            Filter.invalid! if type == "complex" || (TEXT.include?(node.operator) && type != "string") ||
              (ORDER.include?(node.operator) && !%w[string integer decimal dateTime].include?(type))
            if node.literal.kind == :null
              Filter.invalid! unless %i[eq ne].include?(node.operator)
              value = nil
            else
              value = Values.literal(node.literal, descriptor)
            end
            Comparison.new(path, node.operator, value)
          when ValuePath
            Filter.invalid! if parent
            path = access(node.path, nil)
            descriptor = path.descriptors.last
            Filter.invalid! unless path.descriptors.size == 1 && descriptor.fetch(:type) == "complex" && descriptor.fetch(:multiValued, false)
            ValuePath.new(path, bind(node.expression, descriptor))
          else Filter.invalid!
          end
        end

        def access(path, parent)
          if parent
            leaf = parent.fetch(:subAttributes).find { |item| item.fetch(:name).casecmp?(path) }
            Filter.invalid! unless leaf
            descriptors = [leaf].freeze
            keys = [leaf.fetch(:name)].freeze
          else
            resolved = @registry.resolve_attribute(resource_type: @resource_type, path: path)
            descriptors = resolved.descriptors
            keys = (resolved.schema_id == @core ? resolved.segments : [resolved.schema_id] + resolved.segments).freeze
          end
          Filter.invalid! if descriptors.any? { |item| item[:mutability] == "writeOnly" || item[:returned] == "never" }
          Access.new(keys, descriptors)
        end
      end

      module Values
        module_function

        def literal(literal, descriptor)
          type = descriptor.fetch(:type)
          expected = case type
          when "integer", "decimal" then :number
          when "boolean" then :boolean
          else :string
          end
          Filter.invalid! unless literal.kind == expected
          if type == "integer"
            Filter.invalid! unless /\A-?(?:0|[1-9]\d*)\z/.match?(literal.value) && literal.value.size <= 128
            return Integer(literal.value, 10)
          end
          return decimal(literal.value) if type == "decimal"
          normalize(literal.value, descriptor)
        rescue WireError, ArgumentError, TypeError
          Filter.invalid!
        end

        def decimal(text)
          match = /\A-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE]([+-]?\d+))?\z/.match(text)
          raise ArgumentError unless match && text.size <= 128 && (!match[1] || match[1].to_i.abs <= 128)
          Rational(text)
        end

        def normalize(value, descriptor)
          type = descriptor.fetch(:type)
          if type == "decimal"
            raise TypeError unless value.instance_of?(Integer) || (value.instance_of?(Float) && value.finite?)
            return decimal(value.to_s)
          end
          ValueValidator.validate!(descriptor: descriptor.merge(multiValued: false, required: true), value: value)
          case type
          when "string" then (descriptor.fetch(:caseExact, false) ? value.dup : value.downcase(:fold)).freeze
          when "dateTime"
            raise ArgumentError unless /(?:Z|[+-]\d{2}:\d{2})\z/.match?(value)
            DateTime.iso8601(value, Date::GREGORIAN).freeze
          when "binary"
            (value + "=" * ((4 - value.length % 4) % 4)).unpack1("m0").freeze
          when "reference" then value.dup.freeze
          when "integer"
            raise ArgumentError if value.bit_length > 430
            value
          else value
          end
        end
      end

      # Reference evaluator over already scoped, canonical wire snapshots.
      # Each match has its own work budget; encountered malformed values fail closed.
      class Evaluator
        MAX_WORK = 20_000
        MAX_BYTES = 1024 * 1024
        MAX_FIELDS = 256

        # Trusted storage compiler seam; consume only compiler-produced plans.
        attr_reader :expression

        def initialize(expression)
          @expression = expression
          freeze
        end

        def match?(snapshot)
          Run.new.match(@expression, snapshot)
        end

        class Run
          def initialize
            @work = 0
            @bytes = 0
          end

          def match(node, snapshot)
            tick!
            case node
            when Logical
              node.operator == :and ? node.operands.all? { |child| match(child, snapshot) } : node.operands.any? { |child| match(child, snapshot) }
            when Negation then !match(node.expression, snapshot)
            when Presence then values(node.path, snapshot).any? { |value| present?(value) }
            when Comparison
              candidates = values(node.path, snapshot)
              if node.literal.nil?
                node.operator == :eq ? candidates.empty? : !candidates.empty?
              else
                candidates.any? { |value| compare(Values.normalize(value, node.path.descriptors.last), node.operator, node.literal) }
              end
            when ValuePath then values(node.path, snapshot).any? { |item| match(node.expression, item) }
            else raise TypeError, "Invalid compiled filter"
            end
          rescue ArgumentError, WireError
            raise TypeError, "Invalid filter snapshot"
          end

          private

          def tick!(cost = 1, bytes = 0)
            @work += cost
            @bytes += bytes
            raise TypeError, "Filter evaluation budget exceeded" if @work > MAX_WORK || @bytes > MAX_BYTES
          end

          def field(object, key)
            raise TypeError, "Invalid filter snapshot" unless object.is_a?(Hash) && object.size <= MAX_FIELDS
            tick!(object.size + 1)
            # Canonical string-keyed wire snapshots are required, not arbitrary host models.
            object.fetch(key, nil)
          end

          def values(access, snapshot)
            keys = access.keys
            descriptors = access.descriptors
            if keys.size > descriptors.size
              snapshot = field(snapshot, keys.first)
              return [] if snapshot.nil?
              keys = keys.drop(1)
            end
            current = [snapshot]
            keys.zip(descriptors).each do |key, descriptor|
              current = current.flat_map do |object|
                value = field(object, key)
                next [] if value.nil?
                if descriptor.fetch(:multiValued, false)
                  raise TypeError, "Invalid filter snapshot" unless value.is_a?(Array) && value.size <= ValueValidator::MAX_ITEMS
                  tick!(value.size)
                  items = value
                else
                  items = [value]
                end
                items.each do |item|
                  raise TypeError, "Invalid filter snapshot" if item.nil?
                  tick!(1, item.is_a?(String) ? item.bytesize : 0)
                  if descriptor.fetch(:type) == "complex"
                    raise TypeError, "Invalid filter snapshot" unless item.is_a?(Hash) && item.size <= MAX_FIELDS
                  else
                    Values.normalize(item, descriptor)
                  end
                end
                items
              end
            end
            current
          end

          def present?(value)
            !value.nil? && (!value.respond_to?(:empty?) || !value.empty?)
          end

          def compare(left, operator, right)
            tick!
            case operator
            when :eq then left == right
            when :ne then left != right
            when :co then left.include?(right)
            when :sw then left.start_with?(right)
            when :ew then left.end_with?(right)
            when :gt then left > right
            when :ge then left >= right
            when :lt then left < right
            when :le then left <= right
            else raise TypeError, "Invalid compiled filter"
            end
          end
        end
      end
    end
  end
end
