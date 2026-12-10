# frozen_string_literal: true

require_relative "wire_error"

module Scimable
  module Protocol
    # Bounded, synthetic host profile. This is not a general SCIM schema engine.
    module UserProfileAttributes
      STRINGS = %w[displayName title locale].freeze
      NAME_FIELDS = %w[formatted familyName givenName middleName honorificPrefix honorificSuffix].freeze
      COLLECTIONS = %w[emails phoneNumbers].freeze
      CONTACT_FIELDS = %w[value type primary display].freeze
      KEYS = (STRINGS + ["name"] + COLLECTIONS).freeze

      def self.invalid!
        raise WireError.new("Invalid user profile attribute", scim_type: "invalidValue")
      end

      def self.canonical(hash, allowed, strict: true)
        invalid! unless hash.is_a?(Hash)
        result = {}
        hash.each do |key, value|
          name = allowed.find { |candidate| key.is_a?(String) && candidate.casecmp?(key) }
          if name.nil?
            invalid! if strict
            next
          end
          invalid! if result.key?(name)
          result[name] = value
        end
        result
      end

      def self.string(value)
        return nil if value.nil?
        invalid! unless value.is_a?(String) && value.valid_encoding? && value.bytesize <= 1024 && !value.match?(/[[:cntrl:]]/)
        value.empty? ? nil : value.dup
      end

      def self.normalize(key, value)
        return nil if value.nil?
        return string(value) if STRINGS.include?(key)
        if key == "name"
          fields = canonical(value, NAME_FIELDS).transform_values { |item| string(item) }.compact
          return fields.empty? ? nil : fields
        end
        invalid! unless COLLECTIONS.include?(key) && value.is_a?(Array) && value.size <= 50
        items = value.map do |item|
          fields = canonical(item, CONTACT_FIELDS)
          # Display labels are accepted for client compatibility, not persisted or trusted.
          string(fields["display"]) if fields.key?("display")
          contact = string(fields["value"])
          invalid! if contact.nil? || contact.strip.empty?
          result = { "value" => contact }
          type = string(fields["type"])
          result["type"] = type if type
          if fields.key?("primary")
            primary = fields["primary"]
            invalid! unless primary.equal?(true) || primary.equal?(false)
            result["primary"] = primary
          end
          result
        end
        invalid! if items.count { |item| item["primary"] == true } > 1
        items.empty? ? nil : items
      end

      def self.extract(payload)
        canonical(payload, KEYS, strict: false).to_h { |key, value| [key, normalize(key, value)] }
      end

      def self.apply(row, path, verb, operation)
        top, sub, extra = path.split(".", -1)
        key = KEYS.find { |candidate| candidate.casecmp?(top) }
        return false unless key
        invalid! if extra || (sub && key != "name")
        invalid! unless %w[add replace remove].include?(verb)
        invalid! if verb == "remove" ? operation.key?("value") : !operation.key?("value")
        if sub
          field = NAME_FIELDS.find { |candidate| candidate.casecmp?(sub) }
          invalid! unless field
          fields = (row[key] || {}).dup
          fields[field] = verb == "remove" ? nil : string(operation["value"])
          row[key] = fields.compact
          row.delete(key) if row[key].empty?
        elsif verb == "remove"
          row.delete(key)
        else
          value = normalize(key, operation["value"])
          if key == "name" && value
            value = (row[key] || {}).merge(value)
          elsif COLLECTIONS.include?(key) && verb == "add" && value
            # A newly selected primary contact supersedes the previous primary.
            prior = (row[key] || []).map(&:dup)
            prior.each { |item| item["primary"] = false if item["primary"] } if value.any? { |item| item["primary"] }
            value = normalize(key, (prior + value).uniq)
          end
          value.nil? ? row.delete(key) : row[key] = value
        end
        true
      end
    end
  end
end
