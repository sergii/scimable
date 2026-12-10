# frozen_string_literal: true

require "minitest/autorun"
require "scimable"
require_relative "../../tools/quint_connect/lib/quint_connect"

class GroupMembershipReplayTest < Minitest::Test
  TRACE = File.expand_path("../../formal/traces/group_membership.synthetic.itf.json", __dir__)

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "directory-a")
    @members = []
    @planner = Scimable::GroupMemberships.new(resolve_member: lambda do |scope:, member_id:|
      scope.equal?(@scope) && member_id == "alice"
    end)
  end

  def replay(actions = {})
    handlers = {
      "init" => ->(_) { @members = [] },
      "addAlice" => ->(_) { change(add: ["alice"]) },
      "removeAlice" => ->(_) { change(remove: ["alice"]) },
      "rejectBob" => ->(_) { assert_raises(Scimable::InvalidRequest) { change(add: ["bob"]) } }
    }.merge(actions)
    QuintConnect::Replay.new(actions: handlers, observe: -> { { "member" => @members.include?("alice") } })
  end

  def change(**changes)
    @members = @planner.plan(scope: @scope, current: @members, **changes).member_ids
  end

  def test_replays_synthetic_trace_against_real_planner
    assert_equal 6, replay.run_file(TRACE)
    assert_empty @members
  end

  def test_detects_broken_implementation
    assert_raises(QuintConnect::Divergence) do
      replay("addAlice" => ->(_) {}).run_file(TRACE)
    end
  end

  def test_rejects_unknown_action_before_execution
    trace = JSON.parse(File.read(TRACE))
    trace.fetch("states").last["mbt::actionTaken"] = "unknown"
    assert_raises(QuintConnect::UnknownAction) { replay.run(trace) }
    assert_empty @members
  end

  def test_rejects_empty_trace
    assert_raises(QuintConnect::InvalidTrace) { replay.run("states" => []) }
  end

  def test_checks_initial_state
    assert_raises(QuintConnect::Divergence) do
      replay("init" => ->(_) { @members = ["alice"] }).run_file(TRACE)
    end
  end
end
