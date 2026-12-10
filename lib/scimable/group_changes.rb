# frozen_string_literal: true

module Scimable
  # Internal normalized group commands, independent of storage and SCIM wire syntax.
  # The caller owns scoped reads, authorization, transaction boundaries and writes.
  class GroupChanges
    MAX_OPERATIONS = 100

    def initialize(resolve_member:)
      @planner = GroupMemberships.new(resolve_member: resolve_member)
    end

    def replacement(scope:, id:, payload:, current: [])
      validate_scope(scope)
      validate_keys(payload, %i[display_name member_ids])
      id = identifier(id)
      name = display_name(payload[:display_name])
      plan = @planner.plan(scope: scope, current: current,
        replace: member_ids(payload.fetch(:member_ids, [])))
      { id: id, display_name: name, member_ids: plan.member_ids }.freeze
    end

    def patch(scope:, original:, payload:)
      validate_scope(scope)
      validate_keys(payload, %i[display_name member_ids add remove operations])
      # Normalize the trusted snapshot to avoid retaining mutable caller input.
      original = snapshot(original)
      return apply_change(scope, original, payload) unless payload.key?(:operations)

      validate_keys(payload, [:operations])
      operations = payload[:operations]
      unless operations.is_a?(Array) && operations.size.between?(1, MAX_OPERATIONS)
        invalid("Invalid group operation batch")
      end
      operations.reduce(original) { |row, change| apply_change(scope, row, change) }
    end

    private

    def validate_scope(scope)
      raise InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scope)
    end

    def snapshot(row)
      validate_keys(row, %i[id display_name member_ids])
      members = member_ids(row[:member_ids]).map { |id| identifier(id) }.uniq.freeze
      { id: identifier(row[:id]), display_name: display_name(row[:display_name]), member_ids: members }.freeze
    end

    def apply_change(scope, row, change)
      validate_keys(change, %i[display_name member_ids add remove])
      invalid("Empty group patch") if change.empty?
      name = change.key?(:display_name) ? display_name(change[:display_name]) : row.fetch(:display_name)
      plan = @planner.plan(scope: scope, current: row.fetch(:member_ids),
        add: change.fetch(:add, []), remove: change.fetch(:remove, []),
        replace: change.key?(:member_ids) ? member_ids(change[:member_ids]) : nil)
      { id: row.fetch(:id), display_name: name, member_ids: plan.member_ids }.freeze
    end

    def identifier(value)
      invalid("Invalid resource identifier") unless valid_string?(value)
      value.dup.freeze
    end

    def display_name(value)
      invalid("Group display name required") unless valid_string?(value)
      value.dup.freeze
    end

    def valid_string?(value)
      value.is_a?(String) && value.encoding.ascii_compatible? && value.valid_encoding? && !value.strip.empty?
    end

    def member_ids(value)
      invalid("Member identifiers must be an array") unless value.is_a?(Array)
      value
    end

    def validate_keys(payload, allowed)
      invalid("Unsupported group attributes") unless payload.is_a?(Hash) && (payload.keys - allowed).empty?
    end

    def invalid(message)
      raise InvalidRequest, message
    end
  end
end
