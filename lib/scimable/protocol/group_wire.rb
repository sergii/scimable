# frozen_string_literal: true

require "json"
require_relative "wire_error"
require_relative "../group_changes"

module Scimable
  module Protocol
    # Strict, intentionally limited wire normalization. Never trust body or query IDs.
    module GroupWire
      GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
      PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
      LIST = "urn:ietf:params:scim:api:messages:2.0:ListResponse"
      MAX_BODY = 128 * 1024
      MAX_MEMBERS = 1000
      MAX_PAGE = 100
      MEMBER_FILTER = /\Amembers\[value[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\]\z/i

      module_function

      def decode(raw)
        fail_wire("Invalid request body", "invalidSyntax") unless raw.is_a?(String) && raw.bytesize <= MAX_BODY
        # Rack input may be binary-tagged; validate the actual UTF-8 bytes.
        text = raw.dup.force_encoding(Encoding::UTF_8)
        fail_wire("Invalid request encoding", "invalidSyntax") unless text.valid_encoding?
        parse_json(text)
      rescue JSON::ParserError
        fail_wire("Invalid JSON", "invalidSyntax")
      end

      # JSON escapes can decode to invalid UTF-8 even when the input bytes are valid.
      # Check keys and values, including embedded filter literals, before dispatch.
      def parse_json(text)
        value = JSON.parse(text, allow_duplicate_key: false)
        raise JSON::ParserError, "Invalid Unicode scalar" unless valid_json_encoding?(value)
        value
      end

      def valid_json_encoding?(value)
        case value
        when String then value.valid_encoding?
        when Array then value.all? { |item| valid_json_encoding?(item) }
        when Hash then value.all? { |key, item| valid_json_encoding?(key) && valid_json_encoding?(item) }
        else true
        end
      end

      def replacement(body, external_ids: false, expected_id: nil)
        body = without_echoed_id(body, expected_id)
        keys(body, %w[schemas displayName members] + (external_ids ? ["externalId"] : []))
        fail_wire("Invalid Group schema", "invalidSyntax") unless body["schemas"] == [GROUP]
        result = { display_name: body["displayName"], member_ids: members(body.fetch("members", [])) }
        result[:external_id] = body["externalId"] if external_ids && body.key?("externalId")
        result
      end

      def patch(body, external_ids: false, expected_id: nil)
        keys(body, %w[schemas Operations])
        ops = body["Operations"]
        unless body["schemas"] == [PATCH] && ops.is_a?(Array) && ops.size.between?(1, Scimable::GroupChanges::MAX_OPERATIONS)
          fail_wire("Invalid patch document", "invalidSyntax")
        end
        { operations: ops.map { |op| operation(op, external_ids: external_ids, expected_id: expected_id) } }
      end

      def operation(op, external_ids: false, expected_id: nil)
        keys(op, %w[op path value])
        verb = op["op"]
        fail_wire("Unsupported operation", "invalidSyntax") unless verb.is_a?(String) && %w[add replace remove].include?(verb.downcase)
        verb = verb.downcase
        path = op["path"]
        value = op["value"]
        if !op.key?("path") && %w[add replace].include?(verb)
          value = without_echoed_id(value, expected_id)
          keys(value, %w[displayName members] + (external_ids ? ["externalId"] : []))
          fail_wire("Empty patch value", "invalidValue") if value.empty?
          result = {}
          result[:display_name] = value["displayName"] if value.key?("displayName")
          result[:external_id] = value["externalId"] if external_ids && value.key?("externalId")
          result[verb == "add" ? :add : :member_ids] = members(value["members"]) if value.key?("members")
          return result
        end
        fail_wire("Unsupported patch path", "invalidPath") unless path.is_a?(String) && path.bytesize <= 2048
        case path.downcase
        when "externalid"
          if external_ids
            return { external_id: value } if %w[add replace].include?(verb) && op.key?("value")
            return { external_id: nil } if verb == "remove" && !op.key?("value")
          end
        when "displayname"
          return { display_name: value } if %w[add replace].include?(verb) && op.key?("value")
          fail_wire("Required attribute", "mutability") if verb == "remove" && !op.key?("value")
        when "members"
          return { add: members(value) } if verb == "add"
          return { member_ids: members(value) } if verb == "replace"
          return { member_ids: [] } if verb == "remove" && !op.key?("value")
          return { remove: members(value) } if verb == "remove" && op.key?("value")
        end
        match = MEMBER_FILTER.match(path)
        if match && verb == "remove" && !op.key?("value")
          return { remove: [parse_json(match[1])] }
        end
        fail_wire("Unsupported patch path", "invalidPath")
      rescue JSON::ParserError
        fail_wire("Invalid member filter", "invalidPath")
      end

      def members(value)
        unless value.is_a?(Array) && value.size <= MAX_MEMBERS
          fail_wire("Invalid members array", "invalidValue")
        end
        value.map do |member|
          keys(member, %w[value type $ref display])
          validate_display(member["display"]) if member.key?("display")
          unless member["value"].is_a?(String) && member["$ref"].nil? && (!member.key?("type") || member["type"] == "User")
            fail_wire("Invalid direct user reference", "invalidValue")
          end
          member["value"]
        end
      end

      # Okta may echo a server identifier on PUT or pathless PATCH. It is never a selector.
      def without_echoed_id(body, expected_id)
        return body unless body.is_a?(Hash) && body.key?("id")

        fail_wire("Unsupported attributes", "invalidValue") unless expected_id
        fail_wire("Immutable resource identifier", "mutability") unless body["id"] == expected_id
        body.except("id")
      end

      def validate_display(value)
        return if value.nil?

        fail_wire("Invalid display label", "invalidValue") unless value.is_a?(String) && value.valid_encoding? && value.bytesize <= 1024 && !value.match?(/[[:cntrl:]]/)
      end

      def keys(value, allowed)
        fail_wire("Unsupported attributes", "invalidValue") unless value.is_a?(Hash) && (value.keys - allowed).empty?
      end

      def list_query(query, external_ids: false)
        keys(query, %w[startIndex count filter excludedAttributes])
        start = integer(query.fetch("startIndex", "1"))
        count = integer(query.fetch("count", MAX_PAGE.to_s))
        [ [start, 1].max, [[count, 0].max, MAX_PAGE].min,
          equality_filter(query, external_ids: external_ids), exclude_members(query) ]
      end

      def equality_filter(query, external_ids: false)
        return nil unless query.key?("filter")

        filter = query["filter"]
        match = filter.is_a?(String) && filter.bytesize <= 2048 &&
          /\A(displayName|externalId)[ \t]+eq[ \t]+("(?:[^"\\\x00-\x1f]|\\["\\\/bfnrt]|\\u[0-9a-fA-F]{4})*")\z/i.match(filter)
        fail_wire("Unsupported filter", "invalidFilter") unless match
        field = match[1].downcase
        fail_wire("Unsupported filter", "invalidFilter") if field == "externalid" && !external_ids
        [field, parse_json(match[2])]
      rescue JSON::ParserError
        fail_wire("Invalid filter", "invalidFilter")
      end

      def exclude_members(query)
        return false unless query.key?("excludedAttributes")

        value = query["excludedAttributes"]
        fail_wire("Unsupported excludedAttributes", "invalidValue") unless value.is_a?(String) && value.casecmp?("members")
        true
      end

      def show_projection(query)
        keys(query, %w[excludedAttributes])
        exclude_members(query)
      end

      def integer(value)
        fail_wire("Invalid pagination", "invalidValue") unless value.is_a?(String) && /\A-?\d{1,9}\z/.match?(value)
        value.to_i
      end

      def resource(row, exclude_members: false, collection_path: "/scim/v2/Groups")
        id = row.fetch(:id)
        result = { schemas: [GROUP], id: id, displayName: row.fetch(:display_name),
          meta: { resourceType: "Group", location: "#{collection_path}/#{id}" } }
        result[:externalId] = row[:external_id] unless row[:external_id].nil?
        result[:members] = row.fetch(:member_ids).map { |member| { value: member } } unless exclude_members
        result
      end

      def fail_wire(detail, type)
        raise WireError.new(detail, scim_type: type)
      end
    end

  end
end
