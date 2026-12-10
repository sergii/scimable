# frozen_string_literal: true

require "minitest/autorun"
require "set"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"
require "scimable/group_changes"
require "scimable/protocol/user_wire"

class ScopedContractsPropertyTest < Minitest::Test
  SEED = 20261210
  CASES = 1000
  Wire = Scimable::Protocol::UserWire

  def setup
    @random = Random.new(SEED)
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    @ids = Array.new(12) { |i| "user-#{i}" }
    @resolver = ->(scope:, member_id:) { scope.equal?(@scope) && @ids.include?(member_id) }
    @planner = Scimable::GroupMemberships.new(resolve_member: @resolver)
  end

  def sample(pool = @ids)
    Array.new(@random.rand(0..20)) { pool.fetch(@random.rand(pool.length)).dup }
  end

  def test_rejects_non_callable_resolvers_and_untrusted_scope_objects
    [nil, false, true, "resolver", Object.new].each do |resolver|
      assert_raises(ArgumentError) { Scimable::GroupMemberships.new(resolve_member: resolver) }
    end
    [nil, false, true, "tenant", Object.new, { tenant_key: "tenant", directory_key: "directory" }].each do |scope|
      assert_raises(Scimable::InvalidScope) { @planner.plan(scope: scope, current: []) }
    end
  end

  def test_generated_membership_set_algebra_and_idempotence
    CASES.times do |index|
      current = sample
      add = sample
      remove = sample.reject { |id| add.include?(id) }
      before = Marshal.dump([current, add, remove])
      plan = @planner.plan(scope: @scope, current: current, add: add, remove: remove)
      context = "seed=#{SEED} case=#{index}"
      old = current.to_set
      expected = (old - remove.to_set) | add.to_set
      assert_equal expected, plan.member_ids.to_set, context
      assert_equal expected - old, plan.added.to_set, context
      assert_equal old - expected, plan.removed.to_set, context
      assert_equal plan.member_ids.uniq, plan.member_ids, context
      assert_equal before, Marshal.dump([current, add, remove]), context
      assert plan.frozen? && plan.member_ids.all?(&:frozen?), context
      repeated = @planner.plan(scope: @scope, current: plan.member_ids, add: add, remove: remove)
      assert_equal expected, repeated.member_ids.to_set, context
      assert_empty repeated.added, context
      assert_empty repeated.removed, context
    end
  end

  def test_generated_replacement_and_foreign_member_rejection
    CASES.times do |index|
      current, replacement = sample, sample
      original = Marshal.dump([current, replacement])
      plan = @planner.plan(scope: @scope, current: current, replace: replacement)
      context = "seed=#{SEED} case=#{index}"
      assert_equal replacement.uniq, plan.member_ids, context
      assert_equal replacement.to_set - current.to_set, plan.added.to_set, context
      assert_equal current.to_set - replacement.to_set, plan.removed.to_set, context
      assert_raises(Scimable::InvalidRequest, context) do
        @planner.plan(scope: @scope, current: current, replace: replacement + ["foreign"])
      end
      assert_equal original, Marshal.dump([current, replacement]), context
    end
  end

  def test_generated_put_omission_and_rejected_group_batches
    groups = Scimable::GroupChanges.new(resolve_member: @resolver)
    CASES.times do |index|
      optional = @random.rand(2).zero?
      status = (optional ? [true, false, nil] : [true, false]).sample(random: @random)
      row = { "id" => "u-#{index}", "userName" => "before-#{index}" }
      row["active"] = status unless status.nil?
      before = Marshal.dump(row)
      normalized = Wire.replacement({ "schemas" => [Wire::USER], "userName" => "after-#{index}" }, expected_id: row.fetch("id"), allow_unassigned_active: optional)
      changed = Wire.apply_replacement(row, normalized, allow_unassigned_active: optional)
      context = "seed=#{SEED} case=#{index}"
      assert_equal row.key?("active"), changed.key?("active"), context
      assert_equal status, changed.fetch("active"), context unless status.nil?
      assert_equal row.fetch("id"), changed.fetch("id"), context
      assert_equal before, Marshal.dump(row), context
      group = { id: "g-#{index}", display_name: "before", member_ids: sample.uniq }
      group_before = Marshal.dump(group)
      operations = [{ display_name: "after" }, { member_ids: sample }, { add: ["foreign"] }]
      assert_raises(Scimable::InvalidRequest, context) do
        groups.patch(scope: @scope, original: group, payload: { operations: operations })
      end
      assert_equal group_before, Marshal.dump(group), context
    end
  end
end
