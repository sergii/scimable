# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"

class GroupMembershipsTest < Minitest::Test
  parallelize_me!

  def setup
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @members = { ["a", "one"] => %w[shared local], ["a", "two"] => %w[shared other-directory],
                 ["b", "one"] => %w[shared other-tenant] }
    @lookups = []
    @planner = Scimable::GroupMemberships.new(resolve_member: lambda do |scope:, member_id:|
      @lookups << [scope.tenant_key, scope.directory_key, member_id]
      @members.fetch([scope.tenant_key, scope.directory_key], []).include?(member_id)
    end)
  end

  def test_incremental_plan_is_idempotent_and_deduplicates
    plan = @planner.plan(scope: @scope, current: ["shared"], add: %w[local local shared], remove: ["absent"])
    assert_equal %w[shared local], plan.member_ids
    assert_equal ["local"], plan.added
    assert_empty plan.removed
    retry_plan = @planner.plan(scope: @scope, current: plan.member_ids, add: ["local"])
    assert_empty retry_plan.added
    assert_empty retry_plan.removed
  end

  def test_replacement_and_clear
    plan = @planner.plan(scope: @scope, current: ["shared"], replace: ["local"])
    assert_equal ["local"], plan.member_ids
    assert_equal ["local"], plan.added
    assert_equal ["shared"], plan.removed
    clear = @planner.plan(scope: @scope, current: plan.member_ids, replace: [])
    assert_empty clear.member_ids
    assert_equal ["local"], clear.removed
  end

  def test_rejects_cross_tenant_and_cross_directory_references
    %w[other-tenant other-directory missing].each do |id|
      original = ["shared"]
      error = assert_raises(Scimable::InvalidRequest) do
        @planner.plan(scope: @scope, current: original, add: ["local", id])
      end
      assert_equal "Invalid group member reference", error.message
      assert_equal ["shared"], original
      assert_raises(Scimable::InvalidRequest) do
        @planner.plan(scope: @scope, current: original, replace: [id])
      end
    end
    assert @lookups.all? { |tenant, directory, _| tenant == "a" && directory == "one" }
  end

  def test_removing_a_stale_member_does_not_require_resolving_it
    plan = @planner.plan(scope: @scope, current: %w[shared retired], remove: ["retired"])
    assert_equal ["shared"], plan.member_ids
    assert_equal ["retired"], plan.removed
    assert_empty @lookups
  end

  def test_rejects_conflicting_and_malformed_requests
    [{ add: ["local"], remove: ["local"] }, { add: ["local"], replace: [] },
     { add: [nil] }, { add: "local" }, { replace: false }, { add: [" "] },
     { add: ["\xFF".b.force_encoding("UTF-8")] }].each do |arguments|
      assert_raises(Scimable::InvalidRequest) do
        @planner.plan(scope: @scope, current: [], **arguments)
      end
    end
    assert_raises(Scimable::InvalidScope) { @planner.plan(scope: nil, current: []) }
    assert_empty @lookups
  end

  def test_resolver_requires_explicit_true_and_propagates_failure
    [nil, false, "true"].each do |result|
      planner = Scimable::GroupMemberships.new(resolve_member: ->(**) { result })
      assert_raises(Scimable::InvalidRequest) { planner.plan(scope: @scope, current: [], add: ["local"]) }
    end
    planner = Scimable::GroupMemberships.new(resolve_member: ->(**) { raise IOError, "offline" })
    assert_raises(IOError) { planner.plan(scope: @scope, current: [], add: ["local"]) }
  end

  def test_plan_is_immutable_without_freezing_caller_input
    id = String.new("local")
    source = [id]
    plan = @planner.plan(scope: @scope, current: [], add: source)
    id.replace("changed")
    source.clear
    assert_equal ["local"], plan.member_ids
    assert plan.frozen?
    assert plan.member_ids.frozen?
    assert plan.member_ids.first.frozen?
    assert plan.added.frozen?
    assert plan.removed.frozen?
  end
end
