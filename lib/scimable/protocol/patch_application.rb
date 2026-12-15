# frozen_string_literal: true

require_relative "patch"
require_relative "record_replacement"
require_relative "schema_membership"

module Scimable
  module Protocol
    module Patch
      # Pure mutation of a bounded, canonical wire snapshot. No persistence or
      # authorization; the host must apply the result in its scoped transaction.
      class Application
        MAX_SELECTIONS = 1000
        MAX_SNAPSHOT_BYTES = 128 * 1024
        Result = Data.define(:snapshot, :changed)
        # Trusted host handoff. The parsed operations stay bound to this mount's
        # registry. Apply only to a locked, scoped snapshot in the transaction.
        Prepared = Data.define(:engine, :changeset) do
          def resource_type = engine.send(:resource_type)

          def apply(snapshot:)
            Run.new(engine, snapshot).apply(changeset.operations)
          end
        end

        def initialize(registry:, resource_type:)
          @registry = registry
          @resource_type = resource_type.dup.freeze
          @resource = registry.resource_types.fetch(resource_type)
          @core = @resource.fetch(:schema)
          @parser = Parser.new(registry: registry, resource_type: resource_type)
          @paths = PathParser.new(registry: registry, resource_type: resource_type)
          freeze
        end

        def prepare(raw:, echoed_group_id: nil)
          changeset = @parser.parse(raw)
          # Only the authenticated Okta Group HTTP seam supplies the trusted route ID.
          # Normalize the observed pathless replace shape after strict parser validation.
          if @resource_type == "Group" && !echoed_group_id.nil?
            operations = changeset.operations.map do |operation|
              value = operation.value
              # Okta sends a non-authoritative display label alongside the member ID.
              # Keep membership resolution scoped to value and discard only the
              # observed, bounded label on an unfiltered add to the core members.
              path = operation.path
              if operation.verb == :add && path.instance_of?(Path) && !path.selector &&
                  path.resolution.schema_id == @core && path.resolution.segments == ["members"] &&
                  value.is_a?(Array)
                members = value.map do |member|
                  next member unless member.is_a?(Hash) && member.keys.map(&:downcase).sort == %w[display value]

                  label = member.fetch(member.keys.find { |name| name.casecmp?("display") })
                  GroupWire.validate_display(label)
                  member.except(member.keys.find { |name| name.casecmp?("display") }).freeze
                end.freeze
                next Operation.new(operation.verb, path, members)
              end
              next operation unless operation.verb == :replace && operation.path.nil? &&
                value.is_a?(Hash) && value.keys.map(&:downcase).sort == %w[displayname id]

              key = value.keys.find { |name| name.casecmp?("id") }
              Patch.invalid!("mutability") unless value.fetch(key).is_a?(String) && value.fetch(key) == echoed_group_id
              Operation.new(operation.verb, operation.path, value.except(key).freeze)
            end.freeze
            changeset = ChangeSet.new(operations)
          end
          Prepared.new(self, changeset)
        end

        def apply(raw:, snapshot:)
          prepare(raw: raw).apply(snapshot: snapshot)
        end

        private

        attr_reader :registry, :resource_type, :resource, :core, :paths

        class Run
          def initialize(engine, snapshot)
            @registry = engine.send(:registry)
            @resource_type = engine.send(:resource_type)
            @core = engine.send(:core)
            @resource = engine.send(:resource)
            @paths = engine.send(:paths)
            @remaining = MAX_SELECTIONS
            @root = copy(snapshot, [MAX_VALUE_NODES, MAX_SNAPSHOT_BYTES])
            @original = snapshot
            @membership = @root.is_a?(Hash) ? @root["schemas"] : nil
            validate_snapshot!
            @schema_membership = SchemaMembership.new(registry: @registry, resource: @resource, snapshot: @root)
          rescue WireError
            raise TypeError, "Invalid original PATCH snapshot"
          end

          def apply(operations)
            operations.each do |operation|
              if operation.path
                mutate(operation.verb, operation.path, operation.value)
              else
                apply_object(operation.verb, operation.value)
              end
              check_budget!
              validate_snapshot!
            end
            Result.new(freeze_tree(@root), @root != @original)
          end

          private

          def apply_object(verb, object)
            # Keep explicit membership changes in a separate operation, avoiding
            # ambiguity about the order of members in a JSON object.
            fail!("invalidValue") if object.size > 1 && object.keys.any? { |key| key.casecmp?("schemas") }
            object.each do |key, value|
              if (id = @schema_membership.extension_id(key))
                fail!("invalidValue") unless value.is_a?(Hash) && !value.empty?
                value.each do |name, child|
                  fail!("invalidPath") unless AttributeResolver::NAME.match?(name)
                  mutate(verb, @paths.parse("#{id}:#{name}"), child)
                  check_budget!
                end
              else
                fail!("invalidPath") unless AttributeResolver::NAME.match?(key)
                mutate(verb, @paths.parse(key), value)
                check_budget!
              end
            end
          end

          def fail!(type)
            raise WireError.new("Invalid PATCH mutation", scim_type: type)
          end

          def copy(value, budget, depth = 0)
            budget[0] -= 1
            fail!("invalidValue") if budget[0].negative? || depth > MAX_DEPTH
            case value
            when Hash
              value.to_h do |key, item|
                fail!("invalidValue") unless key.is_a?(String) && key.valid_encoding?
                budget[1] -= key.bytesize
                fail!("invalidValue") if budget[1].negative?
                [key.dup, copy(item, budget, depth + 1)]
              end
            when Array
              fail!("invalidValue") if value.size > ValueValidator::MAX_ITEMS
              value.map { |item| copy(item, budget, depth + 1) }
            when String
              budget[1] -= value.bytesize
              fail!("invalidValue") if budget[1].negative? || !ValueValidator.text?(value)
              value.dup
            when Integer
              fail!("invalidValue") if value.bit_length > 430
              value
            when Float
              fail!("invalidValue") unless value.finite?
              value
            when TrueClass, FalseClass, NilClass then value
            else fail!("invalidValue")
            end
          end

          def check_budget!
            copy(@root, [MAX_VALUE_NODES, MAX_SNAPSHOT_BYTES])
          end

          def freeze_tree(value)
            case value
            when Hash then value.each { |key, item| key.freeze; freeze_tree(item) }
            when Array then value.each { |item| freeze_tree(item) }
            end
            value.freeze
          end

          def validate_snapshot!
            allowed = [@core] + @resource.fetch(:schemaExtensions, []).map { |ext| ext.fetch(:schema) }
            unless @root.is_a?(Hash) && @membership.is_a?(Array) && @membership.include?(@core) &&
                @membership.uniq == @membership && (@membership - allowed).empty? && @root["schemas"] == @membership &&
                @root["id"].is_a?(String) && !@root["id"].empty?
              fail!("invalidValue")
            end
            @resource.fetch(:schemaExtensions, []).each do |ext|
              fail!("invalidValue") if ext.fetch(:required, false) && !@membership.include?(ext.fetch(:schema))
            end
            attrs = @registry.schemas.fetch(@core).fetch(:attributes) + @registry.common_attributes(resource_type: @resource_type)
            validate_object!(@root, attrs, @membership - [@core])
            (@membership - [@core]).each do |id|
              validate_object!(@root.fetch(id, {}), @registry.schemas.fetch(id).fetch(:attributes), [])
            end
          end

          def validate_object!(object, descriptors, extensions)
            fail!("invalidValue") unless object.is_a?(Hash) && (object.keys - descriptors.map { |d| d.fetch(:name) } - extensions).empty?
            descriptors.each do |descriptor|
              value = object[descriptor.fetch(:name)]
              ValueValidator.validate!(descriptor: descriptor, value: value)
              next unless descriptor[:type] == "complex" && value
              children = descriptor.fetch(:subAttributes, [])
              (descriptor[:multiValued] ? value : [value]).each { |item| validate_object!(item, children, []) }
            end
          end

          def mutate_extension(verb, id, input)
            if verb == :remove || input.nil?
              @schema_membership.transition!(:replace, @membership - [id])
              @membership = @root.fetch("schemas")
              return
            end
            fail!("invalidValue") unless input.is_a?(Hash)
            fields = input.dup
            # Some clients echo an extension-local schemas marker. Accept only
            # the matching registered URN; never persist the marker.
            marker = fields.keys.find { |key| key.casecmp?("schemas") }
            if marker
              value = fields.delete(marker)
              fail!("invalidValue") unless value.is_a?(Array) && value.size == 1 &&
                value.first.is_a?(String) && value.first.casecmp?(id)
            end
            fail!("invalidValue") if fields.empty?
            @schema_membership.activate!(id)
            @membership = @root.fetch("schemas")
            fields.each do |name, value|
              fail!("invalidPath") unless AttributeResolver::NAME.match?(name)
              mutate(verb, @paths.parse("#{id}:#{name}"), value)
              check_budget!
            end
          end

          def mutate(verb, path, input)
            return mutate_extension(verb, path.schema_id, input) if path.instance_of?(ExtensionPath)

            resolution = path.resolution
            descriptors = resolution.descriptors
            key, child = resolution.segments
            if resolution.schema_id == @core && key == "schemas"
              @schema_membership.transition!(verb, input)
              @membership = @root.fetch("schemas")
              return
            end
            fail!("mutability") if descriptors.any? { |d| d[:mutability] == "readOnly" }
            fail!("mutability") if child && descriptors.first[:mutability] == "immutable"
            object = @root
            unless resolution.schema_id == @core
              unless @membership.include?(resolution.schema_id)
                return if verb == :remove
                fail!("noTarget") if path.selector
                return if input.nil?
                @schema_membership.activate!(resolution.schema_id)
                @membership = @root.fetch("schemas")
              end
              return if verb == :remove && !@root.key?(resolution.schema_id)
              object = (@root[resolution.schema_id] ||= {})
            end
            parent = descriptors.first
            # Nested complex descriptor trees are not supported by this mutation engine.
            fail!("invalidPath") if parent.fetch(:subAttributes, []).any? { |d| d[:type] == "complex" }
            if parent[:multiValued] && child && !path.selector
              fail!("invalidPath")
            elsif path.selector
              filtered(verb, object, key, child, descriptors, path.selector, input)
            elsif child
              return if verb == :remove && object[key].nil?
              target = (object[key] ||= {})
              assign(verb, target, child, descriptors.last, input)
            else
              deduplicate = resolution.schema_id == GroupWire::GROUP && key == "members" &&
                parent.fetch(:subAttributes, []).map { |d| d.fetch(:name) } == ["value"]
              assign(verb, object, key, parent, input, deduplicate: deduplicate)
            end
          end

          def assign(verb, object, key, descriptor, input, deduplicate: false)
            old = object[key]
            if verb == :remove || input.nil?
              fail!("mutability") if descriptor[:required] || (descriptor[:mutability] == "immutable" && !old.nil?)
              if descriptor[:type] == "complex" && !descriptor[:multiValued] && old
                fail!("mutability") if protected_children?(descriptor, old)
              end
              object.delete(key)
              return
            end
            value = canonical(descriptor, input)
            if descriptor[:multiValued]
              fail!("invalidValue") unless value.is_a?(Array)
              reject_read_only_children!(descriptor, value)
              value = value.uniq if deduplicate
              if verb == :replace && descriptor[:type] == "complex" && Array(old).any? { |item|
                descriptor.fetch(:subAttributes, []).any? { |d| d[:mutability] == "readOnly" && item.key?(d.fetch(:name)) }
              }
                fail!("mutability")
              end
              if verb == :add
                added = value.reject { |item| Array(old).include?(item) }.uniq
                value = Array(old) + added
                fail!("mutability") if descriptor[:mutability] == "immutable" && !old.nil? && !added.empty?
                normalize_primary!(descriptor, value, added)
              end
            elsif descriptor[:type] == "complex"
              fail!("invalidValue") unless value.is_a?(Hash)
              value = merge_complex(descriptor, old || {}, value)
            end
            guard!(descriptor, old, value)
            ValueValidator.validate!(descriptor: descriptor, value: value)
            object[key] = value
          end

          def guard!(descriptor, old, value)
            fail!("mutability") if descriptor[:mutability] == "readOnly" ||
              (descriptor[:mutability] == "immutable" && !old.nil? && old != value)
          end

          def protected_children?(descriptor, object)
            descriptor.fetch(:subAttributes, []).any? do |child|
              %w[readOnly immutable].include?(child[:mutability]) && !object[child.fetch(:name)].nil?
            end
          end

          def reject_read_only_children!(descriptor, items)
            return unless descriptor[:type] == "complex"
            items.each do |item|
              fail!("invalidValue") unless item.is_a?(Hash)
              descriptor.fetch(:subAttributes, []).each do |child|
                fail!("mutability") if child[:mutability] == "readOnly" && item.key?(child.fetch(:name))
              end
            end
          end

          def merge_complex(descriptor, old, input)
            value = old.dup
            descriptor.fetch(:subAttributes, []).each do |child|
              key = child.fetch(:name)
              next unless input.key?(key)
              guard!(child, old[key], input[key])
              value[key] = input[key]
            end
            value
          end

          def canonical(descriptor, input)
            value = copy(input, [MAX_VALUE_NODES, MAX_SNAPSHOT_BYTES])
            if descriptor[:multiValued]
              fail!("invalidValue") unless value.is_a?(Array)
              return value.map { |item| canonical_element(descriptor, item) }
            end
            canonical_element(descriptor, value)
          end

          def canonical_element(descriptor, value)
            return value unless descriptor[:type] == "complex" && value
            fail!("invalidValue") unless value.is_a?(Hash)
            value.to_h do |key, item|
              child = descriptor.fetch(:subAttributes, []).find { |d| d.fetch(:name).casecmp?(key) }
              fail!("invalidValue") unless child
              [child.fetch(:name), item]
            end
          end

          def normalize_primary!(descriptor, items, selected)
            marked = selected.select { |item| item.is_a?(Hash) && item["primary"].equal?(true) }
            fail!("invalidValue") if marked.size > 1
            return if marked.empty?
            items.each do |item|
              next unless item.is_a?(Hash) && !item.equal?(marked.first) && item["primary"].equal?(true)
              primary = descriptor.fetch(:subAttributes, []).find { |d| d[:name] == "primary" }
              fail!("mutability") unless primary
              guard!(primary, true, false)
              item["primary"] = false
            end
          end

          def filtered(verb, object, key, child, descriptors, selector, input)
            parent = descriptors.first
            fail!("mutability") if parent[:mutability] == "immutable"
            items = object.fetch(key, []) || []
            @remaining -= items.size
            fail!("invalidValue") if @remaining.negative?
            matches = items.each_index.select { |index| selector.match?(items[index]) }
            return if matches.empty? && verb == :remove
            fail!("noTarget") if matches.empty?
            if child
              fail!("invalidValue") if child == "primary" && input.equal?(true) && matches.size > 1
              matches.each do |index|
                assign(verb, items[index], child, descriptors.last, input)
                check_budget!
              end
              normalize_primary!(parent, items, matches.map { |index| items[index] }) if child == "primary" && input.equal?(true)
            elsif verb == :remove
              items = items.each_with_index.reject { |_, index| matches.include?(index) }.map(&:first)
              fail!("mutability") if parent[:required] && items.empty?
            elsif verb == :replace
              fail!("invalidValue") unless input.is_a?(Hash)
              replacement = parent.merge(multiValued: false)
              matches.each do |index|
                proposed = copy(input, [MAX_VALUE_NODES, MAX_SNAPSHOT_BYTES])
                items[index] = RecordReplacement.call(descriptor: parent, current: items[index], proposed: proposed)
                ValueValidator.validate!(descriptor: replacement, value: items[index])
                check_budget!
              end
              normalize_primary!(parent, items, matches.map { |index| items[index] })
            elsif verb == :add
              fail!("invalidValue") unless input.is_a?(Hash) && !input.empty?
              replacement = parent.merge(multiValued: false)
              matches.each do |index|
                proposed = canonical(replacement, input)
                items[index] = merge_complex(parent, items[index], proposed)
                ValueValidator.validate!(descriptor: replacement, value: items[index])
                check_budget!
              end
              if input.any? { |name, value| name.casecmp?("primary") && value.equal?(true) }
                normalize_primary!(parent, items, matches.map { |index| items[index] })
              end
            else
              fail!("invalidPath")
            end
            ValueValidator.validate!(descriptor: parent, value: items)
            object[key] = items
          end
        end
      end
    end
  end
end
