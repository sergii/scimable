# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"

class MembershipBoundariesTest < Minitest::Test
  def setup
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @planner = Scimable::GroupMemberships.new(resolve_member: ->(**) { true })
  end

  def test_array_and_string_subclasses_are_accepted
    list = Class.new(Array).new
    id = Class.new(String).new("alice")
    list << id
    plan = @planner.plan(scope: @scope, current: [], add: list)
    assert_equal ["alice"], plan.member_ids
    refute_same id, plan.member_ids.first
  end

  def test_all_identifier_inputs_are_validated_before_resolution
    calls = []
    planner = Scimable::GroupMemberships.new(resolve_member: ->(**args) { calls << args; true })
    [nil, 42, "alice".encode("UTF-16LE"), "\xFF".b.force_encoding("UTF-8"), " \t"].each do |value|
      %i[current add remove replace].each do |key|
        args = { current: [], add: ["valid"] }.merge(key => [value])
        args.delete(:add) if key == :replace
        assert_raises(Scimable::InvalidRequest) { planner.plan(scope: @scope, **args) }
      end
    end
    assert_raises(Scimable::InvalidRequest) { planner.plan(scope: @scope, current: [], remove: "alice") }
    assert_empty calls
  end

  def test_replacement_cannot_be_combined_with_removal
    assert_raises(Scimable::InvalidRequest) do
      @planner.plan(scope: @scope, current: ["alice"], remove: ["alice"], replace: [])
    end
  end
end
