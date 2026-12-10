# frozen_string_literal: true

require_relative "wire_error"

module Scimable
  module Protocol
    module Patch
      # Operates only on a detached canonical resource. Registration does not
      # authorize writes; the host must enforce policy for every transition.
      class SchemaMembership
        def initialize(registry:, resource:, snapshot:)
          @registry = registry
          @snapshot = snapshot
          @core = resource.fetch(:schema)
          extensions = resource.fetch(:schemaExtensions, [])
          @allowed = [@core] + extensions.map { |extension| extension.fetch(:schema) }
          @required = [@core] + extensions.select { |extension| extension.fetch(:required, false) }.map { |extension| extension.fetch(:schema) }
        end

        def extension_id(name)
          return unless name.is_a?(String) && name.ascii_only?
          (@allowed - [@core]).find { |id| id.casecmp?(name) }
        end

        def activate!(id)
          fail!("invalidPath") unless extension_id(id) == id
          transition!(:add, [id]) unless @snapshot.fetch("schemas").include?(id)
        end

        def transition!(verb, input)
          fail!("mutability") unless %i[add replace].include?(verb)
          fail!("invalidValue") unless input.is_a?(Array) && input.size <= @allowed.size
          ids = input.map do |name|
            fail!("invalidValue") unless name.is_a?(String) && name.ascii_only?
            @allowed.find { |id| id.casecmp?(name) } || fail!("invalidValue")
          end
          fail!("invalidValue") unless ids.uniq == ids
          previous = @snapshot.fetch("schemas")
          next_ids = verb == :add ? previous | ids : ids
          fail!("mutability") unless (@required - next_ids).empty?
          removed = previous - next_ids
          removed.each do |id|
            attributes = @registry.schemas.fetch(id).fetch(:attributes)
            fail!("mutability") if protected_value?(@snapshot.fetch(id, {}), attributes)
          end
          removed.each { |id| @snapshot.delete(id) }
          @snapshot["schemas"] = next_ids
        end

        private

        def protected_value?(object, descriptors)
          descriptors.any? do |descriptor|
            value = object[descriptor.fetch(:name)]
            next false if value.nil?
            next true if %w[readOnly immutable].include?(descriptor[:mutability])
            next false unless descriptor[:type] == "complex"
            items = descriptor[:multiValued] ? value : [value]
            items.any? { |item| protected_value?(item, descriptor.fetch(:subAttributes, [])) }
          end
        end

        def fail!(type)
          raise WireError.new("Invalid PATCH schema transition", scim_type: type)
        end
      end
    end
  end
end
