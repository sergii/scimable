# frozen_string_literal: true

require_relative "wire_error"

module Scimable
  module Protocol
    module Patch
      # Replace one selected complex record while preserving server-managed
      # children and assigned immutable values. The caller validates the result.
      module RecordReplacement
        module_function

        def call(descriptor:, current:, proposed:)
          invalid!("invalidValue") unless current.is_a?(Hash) && proposed.is_a?(Hash)
          children = descriptor.fetch(:subAttributes, [])
          result = {}
          proposed.each do |key, value|
            invalid!("invalidValue") unless key.is_a?(String)
            child = children.find { |item| item.fetch(:name).casecmp?(key) }
            invalid!("invalidValue") unless child
            name = child.fetch(:name)
            invalid!("invalidValue") if result.key?(name)
            invalid!("mutability") if child[:mutability] == "readOnly"
            if child[:mutability] == "immutable" && !current[name].nil? && current[name] != value
              invalid!("mutability")
            end
            result[name] = value
          end
          children.each do |child|
            name = child.fetch(:name)
            if %w[readOnly immutable].include?(child[:mutability]) && current.key?(name) && !result.key?(name)
              result[name] = current[name]
            end
          end
          result
        end

        def invalid!(type)
          raise WireError.new("Invalid PATCH mutation", scim_type: type)
        end
      end
    end
  end
end
