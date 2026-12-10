# frozen_string_literal: true

module Scimable
  # Computes a change plan; never writes to storage or grants application roles.
  class GroupMemberships
    Plan = Struct.new(:member_ids, :added, :removed, keyword_init: true)

    def initialize(resolve_member:)
      raise ArgumentError, "Callable member resolver required" unless resolve_member.respond_to?(:call)

      @resolve_member = resolve_member
    end

    def plan(scope:, current:, add: [], remove: [], replace: nil)
      raise InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scope)

      previous = identifiers(current)
      additions = identifiers(add)
      removals = identifiers(remove)
      if !replace.nil? && (!additions.empty? || !removals.empty?)
        raise InvalidRequest, "Replacement cannot be combined with incremental changes"
      end
      unless (additions & removals).empty?
        raise InvalidRequest, "Conflicting membership changes"
      end

      if replace.nil?
        desired = (previous - removals) | additions
        candidates = additions
      else
        desired = identifiers(replace)
        candidates = desired
      end

      candidates.each do |id|
        unless @resolve_member.call(scope: scope, member_id: id).equal?(true)
          raise InvalidRequest, "Invalid group member reference"
        end
      end

      Plan.new(member_ids: desired.freeze, added: (desired - previous).freeze,
               removed: (previous - desired).freeze).freeze
    end

    private

    def identifiers(values)
      raise InvalidRequest, "Member identifiers must be an array" unless values.is_a?(Array)

      values.map do |value|
        unless value.is_a?(String) && value.encoding.ascii_compatible? &&
            value.valid_encoding? && !value.strip.empty?
          raise InvalidRequest, "Invalid group member reference"
        end

        value.dup.freeze
      end.uniq
    end
  end
end
