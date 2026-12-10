# frozen_string_literal: true

require "minitest/autorun"
require "hegel"
require "set"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"
require "scimable/protocol/user_wire"

class HegelContractTest < Minitest::Test
  include Hegel::Syntax::Methods

  def test_membership_algebra
    scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    planner = Scimable::GroupMemberships.new(resolve_member: ->(scope:, member_id:) { member_id.start_with?("u") })
    ids = arrays(integers(min_value: 0, max_value: 20), max_size: 25)
    Hegel.test(test_cases: 300, derandomize: true, show_statistics: true) do |tc|
      current, add, remove = Array.new(3) { tc.draw(ids).map { |i| "u#{i}" } }
      remove -= add
      before = Marshal.dump([current, add, remove])
      plan = planner.plan(scope: scope, current: current, add: add, remove: remove)
      expected = (current.to_set - remove.to_set) | add.to_set
      observed = plan.member_ids.to_set
      observed = observed - add.to_set if ENV["MUTANT"] == "1"
      assert_equal expected, observed
      assert_equal expected - current.to_set, plan.added.to_set
      assert_equal current.to_set - expected, plan.removed.to_set
      assert_equal before, Marshal.dump([current, add, remove])
    end
  end

  def test_put_omission
    wire = Scimable::Protocol::UserWire
    Hegel.test(test_cases: 100, derandomize: true, show_statistics: true) do |tc|
      optional = tc.draw(booleans)
      status = tc.draw(sampled_from(optional ? [true, false, nil] : [true, false]))
      suffix = tc.draw(integers(min_value: 0, max_value: 1_000_000))
      row = { "id" => "u#{suffix}", "userName" => "before" }
      row["active"] = status unless status.nil?
      payload = wire.replacement({ "schemas" => [wire::USER], "userName" => "after#{suffix}" }, expected_id: row.fetch("id"), allow_unassigned_active: optional)
      result = wire.apply_replacement(row, payload, allow_unassigned_active: optional)
      assert_equal row.key?("active"), result.key?("active")
      assert_equal status, result.fetch("active"), "active changed" unless status.nil?
      assert_equal row.fetch("id"), result.fetch("id")
    end
  end
end
