# frozen_string_literal: true

require_relative "protocol/user_wire"

module Scimable
  # Explicit mapping between normalized SCIM wire attributes and host data.
  # PATCH paths and verbs remain protocol strings; operation keys are symbols.
  module UserData
    WIRE = Protocol::UserWire
    ENTERPRISE = Protocol::EnterpriseUserAttributes::URN
    ROOT = { "id" => :id, "userName" => :user_name, "active" => :active,
      "externalId" => :external_id, "displayName" => :display_name, "title" => :title,
      "locale" => :locale, "name" => :name, "emails" => :emails,
      "phoneNumbers" => :phone_numbers, "group_ids" => :group_ids, ENTERPRISE => :enterprise }.freeze
    NAME = { "formatted" => :formatted, "familyName" => :family_name, "givenName" => :given_name,
      "middleName" => :middle_name, "honorificPrefix" => :honorific_prefix, "honorificSuffix" => :honorific_suffix }.freeze
    CONTACT = { "value" => :value, "type" => :type, "primary" => :primary, "display" => :display }.freeze
    ENTERPRISE_FIELDS = { "employeeNumber" => :employee_number, "costCenter" => :cost_center,
      "organization" => :organization, "division" => :division, "department" => :department, "manager" => :manager }.freeze
    MANAGER = { "value" => :value, "$ref" => :reference, "displayName" => :display_name }.freeze
    module_function

    def from_wire(attributes)
      map_hash(attributes, ROOT, :host, root: true)
    end

    def to_wire(attributes)
      map_hash(attributes, ROOT, :wire, root: true)
    end

    def patch_from_wire(payload)
      { operations: payload.fetch(:operations).map do |op|
        result = { op: op.fetch("op"), path: op.fetch("path") }
        result[:value] = patch_value(result.fetch(:path), op.fetch("value"), :host) if op.key?("value")
        result
      end }
    end

    def patch_to_wire(payload)
      { operations: payload.fetch(:operations).map do |op|
        result = { "op" => op.fetch(:op), "path" => op.fetch(:path) }
        result["value"] = patch_value(result.fetch("path"), op.fetch(:value), :wire) if op.key?(:value)
        result
      end }
    end

    def apply_replacement(snapshot, payload, allow_unassigned_active: false)
      from_wire(WIRE.apply_replacement(to_wire(snapshot), to_wire(payload), allow_unassigned_active: allow_unassigned_active))
    end

    def apply_patch(snapshot, payload, allow_unassigned_active: false)
      from_wire(WIRE.apply_patch(to_wire(snapshot), patch_to_wire(payload), allow_unassigned_active: allow_unassigned_active))
    end

    def map_hash(hash, fields, direction, root: false)
      raise TypeError, "Invalid User attribute map" unless hash.is_a?(Hash)
      result = {}
      hash.each do |key, value|
        if direction == :host
          raise TypeError, "Invalid User wire key" unless key.is_a?(String)
          wire = fields.keys.find { |candidate| candidate.casecmp?(key) }
          host = fields[wire]
        else
          raise TypeError, "Invalid User host key" unless key.is_a?(Symbol)
          host = key
          wire = fields.key(host)
        end
        next if root && !wire
        raise TypeError, "Unknown User attribute" unless wire
        output = direction == :host ? host : wire
        raise TypeError, "Duplicate User attribute" if result.key?(output)
        result[output] = nested_value(wire, value, direction)
      end
      result
    end

    def nested_value(wire, value, direction)
      return nil if value.nil?
      case wire
      when "name" then map_hash(value, NAME, direction)
      when "emails", "phoneNumbers"
        raise TypeError, "Invalid User contact collection" unless value.is_a?(Array)
        value.map { |item| map_hash(item, CONTACT, direction) }
      when ENTERPRISE then map_hash(value, ENTERPRISE_FIELDS, direction)
      when "manager" then map_hash(value, MANAGER, direction)
      else value
      end
    end

    def patch_value(path, value, direction)
      return nil if value.nil?
      key = ["name", "emails", "phoneNumbers", ENTERPRISE].find { |candidate| candidate.casecmp?(path) }
      key = "manager" if path.casecmp?("#{ENTERPRISE}:manager")
      key ? nested_value(key, value, direction) : value
    end
  end
end
