# frozen_string_literal: true

require_relative "wire_error"
require_relative "user_profile_attributes"

module Scimable
  module Protocol
    # Bounded reference-host extension, not a general SCIM schema engine.
    module EnterpriseUserAttributes
      URN = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User".freeze
      USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User".freeze
      STRINGS = %w[employeeNumber costCenter organization division department].freeze
      FIELDS = (STRINGS + ["manager"]).freeze

      def self.invalid!
        raise WireError.new("Invalid enterprise attribute", scim_type: "invalidValue")
      end

      def self.manager(value, reference_root: "/scim/v2/Users", store_reference: true)
        return nil if value.nil?
        fields = UserProfileAttributes.canonical(value, %w[value $ref displayName])
        UserProfileAttributes.string(fields["displayName"]) if !store_reference && fields.key?("displayName")
        id = UserProfileAttributes.string(fields["value"])
        invalid! if id.nil? || id.strip.empty?
        invalid! unless store_reference || (id.ascii_only? && /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/.match?(id))
        ref = "#{reference_root}/#{id}" if reference_root
        invalid! if !fields["$ref"].nil? && fields["$ref"] != ref
        # Never dereference a client-supplied URI or persist read-only displayName.
        store_reference ? { "value" => id, "$ref" => ref } : { "value" => id }
      end

      def self.normalize(key, value, **options)
        key == "manager" ? manager(value, **options) : UserProfileAttributes.string(value)
      end

      def self.extract(payload, require_schema: false)
        fields = UserProfileAttributes.canonical(payload, [URN], strict: false)
        return nil unless fields.key?(URN)
        if require_schema
          schemas = payload["schemas"]
          invalid! unless schemas.is_a?(Array) && schemas.include?(URN)
        end
        value = fields[URN]
        return nil if value.nil?
        normalized = UserProfileAttributes.canonical(value, FIELDS).to_h { |key, item| [key, normalize(key, item)] }.compact
        normalized.empty? ? nil : normalized
      end

      def self.apply(row, path, verb, operation, **options)
        return false unless path.casecmp?(URN) || path.downcase.start_with?(URN.downcase + ":")
        invalid! unless %w[add replace remove].include?(verb)
        invalid! if verb == "remove" ? operation.key?("value") : !operation.key?("value")
        fields = (row[URN] || {}).dup
        if path.casecmp?(URN)
          if verb == "remove" || operation["value"].nil?
            fields = {}
          else
            changes = UserProfileAttributes.canonical(operation["value"], FIELDS)
            changes.each do |key, value|
              normalized = normalize(key, value, **options)
              normalized.nil? ? fields.delete(key) : fields[key] = normalized
            end
          end
        else
          attribute = path[(URN.length + 1)..]
          top, sub, extra = attribute.split(".", -1)
          key = FIELDS.find { |field| field.casecmp?(top) }
          invalid! unless key && !extra && (sub.nil? || (key == "manager" && sub.casecmp?("value")))
          item = if verb == "remove"
            nil
          elsif sub
            operation["value"].nil? ? nil : manager({ "value" => operation["value"] }, **options)
          else
            normalize(key, operation["value"], **options)
          end
          item.nil? ? fields.delete(key) : fields[key] = item
        end
        fields.empty? ? row.delete(URN) : row[URN] = fields
        true
      end

      # Normalize mounted input to host data without storing transport URLs.
      def self.mount_attributes(value, reference_root: nil)
        return nil if value.nil?
        fields = UserProfileAttributes.canonical(value, FIELDS)
        fields.to_h { |key, item| [key, normalize(key, item, reference_root: reference_root, store_reference: false)] }
      end

      def self.mount_operation(op, reference_root: nil)
        path, verb = op.values_at("path", "op")
        # Extension model serializers may include their own schema marker. Accept
        # only the matching URN, and never forward the marker to host storage.
        if path.casecmp?(URN) && verb != "remove" && op["value"].is_a?(Hash)
          value = UserProfileAttributes.canonical(op["value"], FIELDS + ["schemas"])
          invalid! if value.key?("schemas") && value.delete("schemas") != [URN]
          op = op.merge("value" => value)
        end
        # Validate the complete path/value before dispatch; preserve nulls for removals.
        apply({}, path, verb, op, reference_root: reference_root, store_reference: false)
        return op if verb == "remove" || op["value"].nil?
        value = if path.casecmp?(URN)
          mount_attributes(op["value"], reference_root: reference_root)
        elsif path.casecmp?("#{URN}:manager")
          manager(op["value"], reference_root: reference_root, store_reference: false)
        else
          op["value"]
        end
        op.merge("value" => value)
      end

      def self.sync_schema(row)
        if row[URN] && !row[URN].empty?
          row["schemas"] = [USER_SCHEMA, URN]
        else
          row.delete(URN)
          row["schemas"] = [USER_SCHEMA]
        end
      end
    end
  end
end
