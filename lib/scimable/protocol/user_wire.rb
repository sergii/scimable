# frozen_string_literal: true

require_relative "group_wire"
require_relative "user_profile_attributes"
require_relative "enterprise_user_attributes"

module Scimable
  module Protocol
    # Bounded User wire contract. The host applies patches inside its transaction.
    module UserWire
      USER = "urn:ietf:params:scim:schemas:core:2.0:User"
      PATCH = GroupWire::PATCH
      LIST = GroupWire::LIST
      EMAIL_TYPE_PATH = /\Aemails\[type[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\]\.value\z/i
      module_function

      def fields(external_ids:, profile_attributes:, enterprise_attributes: false)
        %w[userName active] + (external_ids ? ["externalId"] : []) + (profile_attributes ? UserProfileAttributes::KEYS : []) + (enterprise_attributes ? [EnterpriseUserAttributes::URN] : [])
      end

      def replacement(body, expected_id: nil, external_ids: false, profile_attributes: false, enterprise_attributes: false, reference_root: nil, allow_unassigned_active: false, default_active: expected_id.nil? && !allow_unassigned_active)
        body = GroupWire.without_echoed_id(body, expected_id)
        allowed = fields(external_ids: external_ids, profile_attributes: profile_attributes, enterprise_attributes: enterprise_attributes)
        body = UserProfileAttributes.canonical(body, ["schemas"] + allowed)
        schemas = body.delete("schemas")
        extension = EnterpriseUserAttributes::URN
        valid_schemas = schemas == [USER] || (enterprise_attributes && schemas.is_a?(Array) && schemas.size == 2 && schemas.include?(USER) && schemas.include?(extension))
        fail_wire("Invalid User schema", "invalidSyntax") unless valid_schemas && (!body.key?(extension) || schemas.include?(extension))
        result = { "userName" => username(body["userName"]) }
        if body.key?("active")
          value = body["active"]
          result["active"] = allow_unassigned_active && value.nil? ? nil : boolean(value)
        elsif default_active
          result["active"] = true
        end
        (allowed - %w[userName active]).each do |key|
          next unless body.key?(key)
          result[key] = if key == extension
            values = EnterpriseUserAttributes.mount_attributes(body[key], reference_root: reference_root)&.compact
            values unless values.nil? || values.empty?
          else
            attribute(key, body[key])
          end
        end
        # A nil active in a PUT payload is an explicit clear, not an omission.
        result.reject { |key, value| value.nil? && !(expected_id && key == "active") }
      end

      # Apply a normalized PUT payload inside the host's write transaction.
      # Missing active preserves the current assignment; explicit nil clears it.
      def apply_replacement(snapshot, payload, allow_unassigned_active: false)
        row = payload.merge("id" => snapshot.fetch("id"))
        row["active"] = snapshot["active"] if !payload.key?("active") && snapshot.key?("active")
        if allow_unassigned_active && row["active"].nil?
          row.delete("active")
        else
          boolean(row["active"])
        end
        row
      end

      def patch(body, expected_id: nil, external_ids: false, profile_attributes: false, enterprise_attributes: false, reference_root: nil, allow_unassigned_active: false, accept_string_active: true)
        raise ArgumentError, "Invalid boolean normalization option" unless accept_string_active.equal?(true) || accept_string_active.equal?(false)
        GroupWire.keys(body, %w[schemas Operations])
        ops = body["Operations"]
        fail_wire("Invalid patch document", "invalidSyntax") unless body["schemas"] == [PATCH] && ops.is_a?(Array) && ops.size.between?(1, 100)
        allowed = fields(external_ids: external_ids, profile_attributes: profile_attributes, enterprise_attributes: enterprise_attributes)
        normalized = ops.flat_map do |op|
          GroupWire.keys(op, %w[op path value])
          verb = op["op"]
          fail_wire("Invalid patch operation", "invalidSyntax") unless verb.is_a?(String) && %w[add replace remove].include?(verb.downcase)
          verb = verb.downcase
          fail_wire("Invalid patch value", "invalidValue") if verb == "remove" ? op.key?("value") : !op.key?("value")
          if !op.key?("path") && verb != "remove"
            values = GroupWire.without_echoed_id(op["value"], expected_id)
            values = UserProfileAttributes.canonical(values, allowed)
            fail_wire("Empty patch", "invalidValue") if values.empty?
            values.map { |key, value| { "op" => verb, "path" => key, "value" => value } }
          else
            path = op["path"]
            fail_wire("Invalid patch path", "invalidPath") unless path.is_a?(String) && path.bytesize <= 2048
            if enterprise_attributes && enterprise_path?(path)
              next [op.merge("op" => verb)]
            end
            if profile_attributes && verb == "replace" && EMAIL_TYPE_PATH.match?(path)
              next [op.merge("op" => verb)]
            end
            top, sub, extra = path.split(".", -1)
            key = allowed.find { |field| field.casecmp?(top.to_s) }
            fail_wire("Unsupported patch path", "invalidPath") unless key && !extra && (!sub || (key == "name" && UserProfileAttributes::NAME_FIELDS.any? { |field| field.casecmp?(sub) }))
            [op.merge("op" => verb, "path" => sub ? "#{key}.#{sub}" : key)]
          end
        end
        # Validate each operation without reading or changing host state.
        normalized = normalized.map do |op|
          if enterprise_attributes && enterprise_path?(op.fetch("path"))
            EnterpriseUserAttributes.mount_operation(op, reference_root: reference_root)
          elsif EMAIL_TYPE_PATH.match?(op.fetch("path"))
            type, value = filtered_email_values(op)
            op.merge("path" => "emails[type eq #{JSON.generate(type)}].value", "value" => value)
          else
            # Accept the narrow Entra-style string representation in PATCH only.
            if accept_string_active && op.fetch("path") == "active" && op.key?("value") && op["value"].is_a?(String)
              value = op["value"]
              op = op.merge("value" => value.casecmp?("true")) if value.casecmp?("true") || value.casecmp?("false")
            end
            apply_operation({}, op, allow_unassigned_active: allow_unassigned_active)
            op
          end
        end
        { operations: normalized }
      end

      # Does not mutate the supplied snapshot during application. The host must atomically validate
      # uniqueness and persist the complete result (or roll back all changes).
      def apply_patch(snapshot, payload, allow_unassigned_active: false)
        row = snapshot.dup
        payload.fetch(:operations).each { |op| apply_operation(row, op, allow_unassigned_active: allow_unassigned_active) }
        row
      end

      def enterprise_path?(path)
        urn = EnterpriseUserAttributes::URN
        path.casecmp?(urn) || path.downcase.start_with?(urn.downcase + ":")
      end

      def apply_operation(row, op, allow_unassigned_active: false)
        path, verb = op.values_at("path", "op")
        if EMAIL_TYPE_PATH.match?(path)
          return replace_filtered_email(row, op)
        end
        return if EnterpriseUserAttributes.apply(row, path, verb, op, reference_root: nil, store_reference: false)
        return if UserProfileAttributes.apply(row, path, verb, op)
        if allow_unassigned_active && path == "active" && (verb == "remove" || op["value"].nil?)
          row.delete("active")
        elsif verb == "remove"
          fail_wire("Required attribute", "mutability") unless path == "externalId"
          row.delete(path)
        else
          value = attribute(path, op["value"])
          value.nil? ? row.delete(path) : row[path] = value
        end
      end

      # Only equality on email type and replacement of value are supported.
      # Validate syntax separately from matching against the host snapshot.
      def filtered_email_values(op)
        match = EMAIL_TYPE_PATH.match(op.fetch("path"))
        fail_wire("Unsupported patch path", "invalidPath") unless match && op.fetch("op") == "replace"
        type = UserProfileAttributes.string(GroupWire.parse_json(match[1]))
        value = UserProfileAttributes.string(op["value"])
        fail_wire("Invalid email type or value", "invalidValue") if type.nil? || type.strip.empty? || value.nil? || value.strip.empty?
        [type, value]
      rescue JSON::ParserError
        fail_wire("Invalid email type filter", "invalidPath")
      end

      def replace_filtered_email(row, op)
        type, value = filtered_email_values(op)
        items = UserProfileAttributes.normalize("emails", row["emails"]) || []
        matched = false
        items = items.map do |item|
          next item unless item["type"]&.casecmp?(type)
          matched = true
          item.merge("value" => value)
        end
        fail_wire("No matching email", "noTarget") unless matched
        row["emails"] = items
      end

      def attribute(key, value)
        case key
        when "userName" then username(value)
        when "active" then boolean(value)
        when "externalId"
          return nil if value.nil?
          result = UserProfileAttributes.string(value)
          fail_wire("Invalid externalId", "invalidValue") if result.nil? || result.strip.empty?
          result
        else UserProfileAttributes.normalize(key, value)
        end
      end

      def username(value)
        result = UserProfileAttributes.string(value)
        fail_wire("userName required", "invalidValue") if result.nil? || result.strip.empty?
        result
      end

      def boolean(value)
        fail_wire("active must be boolean", "invalidValue") unless value.equal?(true) || value.equal?(false)
        value
      end

      def list_query(query, external_ids: false)
        GroupWire.keys(query, %w[startIndex count filter])
        start = [GroupWire.integer(query.fetch("startIndex", "1")), 1].max
        count = [[GroupWire.integer(query.fetch("count", "100")), 0].max, GroupWire::MAX_PAGE].min
        filter = nil
        if query.key?("filter")
          raw = query["filter"]
          match = raw.is_a?(String) && raw.bytesize <= 2048 && /\A(userName|externalId)[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\z/i.match(raw)
          fail_wire("Unsupported filter", "invalidFilter") unless match
          key = match[1].casecmp?("userName") ? "userName" : "externalId"
          fail_wire("Unsupported filter", "invalidFilter") if key == "externalId" && !external_ids
          filter = [key, GroupWire.parse_json(match[2])]
        end
        [start, count, filter]
      rescue JSON::ParserError
        fail_wire("Invalid filter", "invalidFilter")
      end

      def fail_wire(detail, type)
        GroupWire.fail_wire(detail, type)
      end
    end
  end
end
