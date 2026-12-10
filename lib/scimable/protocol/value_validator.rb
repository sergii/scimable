# frozen_string_literal: true

require "date"
require "uri"
require_relative "wire_error"

module Scimable
  module Protocol
    # Bounded validation of decoded JSON values against trusted descriptors.
    # No coercion, authorization, reference fetching, persistence or PATCH application.
    module ValueValidator
      MAX_STRING_BYTES = 128 * 1024
      MAX_ITEMS = 1000
      DATE_TIME = /\A\d{4}-\d{2}-\d{2}T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d{1,9})?(?:Z|[+-](?:0\d|1[0-3]):[0-5]\d|[+-]14:00)?\z/
      module_function

      def validate!(descriptor:, value:)
        multi = descriptor.fetch(:multiValued, false)
        if unassigned?(value, multi)
          invalid! if descriptor.fetch(:required, false)
          return value
        end
        if multi
          invalid! unless value.is_a?(Array) && value.size <= MAX_ITEMS
          value.each { |item| validate_element!(descriptor, item) }
          if descriptor.fetch(:type) == "complex"
            primary = value.count { |item| item.any? { |key, child| key.casecmp?("primary") && child.equal?(true) } }
            invalid! if primary > 1
          end
        else
          validate_element!(descriptor, value)
        end
        value
      end

      # Only an isolated single-valued primitive leaf is supported here. Whole
      # complex/multi-valued changes require the future operation-aware engine.
      # The caller supplies the actual current leaf value under the write lock.
      def validate_leaf_assignment!(resolution:, current:, proposed:)
        descriptors = resolution.descriptors
        leaf = descriptors.last
        if descriptors.any? { |item| item.fetch(:multiValued, false) } || leaf.fetch(:type) == "complex"
          raise WireError.new("Operation-aware validation required", scim_type: "invalidPath")
        end
        if descriptors.any? { |item| item.fetch(:mutability, "readWrite") == "readOnly" } ||
            descriptors[0...-1].any? { |item| item.fetch(:mutability, "readWrite") == "immutable" } ||
            (leaf.fetch(:mutability, "readWrite") == "immutable" && !current.nil? && current != proposed)
          raise WireError.new("Attribute mutation denied", scim_type: "mutability")
        end
        validate!(descriptor: leaf, value: proposed)
      end

      def unassigned?(value, multi)
        value.nil? || (multi && value.is_a?(Array) && value.empty?)
      end

      def validate_element!(descriptor, value)
        valid = case descriptor.fetch(:type)
        when "string" then text?(value)
        when "boolean" then value.equal?(true) || value.equal?(false)
        when "integer" then value.instance_of?(Integer)
        when "decimal" then value.instance_of?(Float) && value.finite?
        when "dateTime" then date_time?(value)
        when "reference" then reference?(value)
        when "binary" then binary?(value)
        when "complex" then complex!(descriptor, value)
        else false
        end
        invalid! unless valid
      end

      def text?(value)
        value.is_a?(String) && value.bytesize <= MAX_STRING_BYTES && value.valid_encoding? &&
          (value.encoding == Encoding::UTF_8 || value.ascii_only?)
      end

      # Deliberately bounded subset of xsd:dateTime; no leap-second or 24:00 form.
      def date_time?(value)
        return false unless text?(value) && value.ascii_only? && DATE_TIME.match?(value)
        DateTime.iso8601(value, Date::GREGORIAN).year.positive?
      rescue ArgumentError
        false
      end

      # Syntax only: the host must resolve and validate reference type and scope.
      def reference?(value)
        return false unless text?(value) && value.ascii_only? && !value.empty? && !value.match?(/[%](?![0-9a-f]{2})/i)
        URI.parse(value)
        true
      rescue URI::InvalidURIError
        false
      end

      # Standard Base64 alphabet, with optional omitted padding. No new gem.
      def binary?(value)
        return false unless text?(value) && value.ascii_only? && /\A[A-Za-z0-9+\/]*={0,2}\z/.match?(value)
        padded = value.include?("=") ? value : value + "=" * ((4 - value.length % 4) % 4)
        decoded = padded.unpack1("m0")
        [decoded].pack("m0") == padded
      rescue ArgumentError
        false
      end

      def complex!(descriptor, value)
        invalid! unless value.is_a?(Hash)
        subattributes = descriptor.fetch(:subAttributes, [])
        invalid! if value.size > subattributes.size
        normalized = {}
        value.each do |key, item|
          invalid! unless key.is_a?(String) && key.ascii_only?
          sub = subattributes.find { |candidate| candidate.fetch(:name).casecmp?(key) }
          invalid! unless sub
          name = sub.fetch(:name)
          invalid! if normalized.key?(name)
          normalized[name] = item
        end
        subattributes.each { |sub| validate!(descriptor: sub, value: normalized[sub.fetch(:name)]) }
        true
      end

      def invalid!
        raise WireError.new("Invalid attribute value", scim_type: "invalidValue")
      end
    end
  end
end
