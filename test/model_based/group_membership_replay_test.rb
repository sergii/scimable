# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"
require_relative "../../tools/quintable/lib/quintable"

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
    observer = lambda do
      assert_includes [[], ["alice"]], @members
      { "member" => @members.include?("alice") }
    end
    Quintable::Replay.new(actions: handlers, observe: observer)
  end

  def change(**changes)
    @members = @planner.plan(scope: @scope, current: @members, **changes).member_ids
  end

  def test_replays_synthetic_trace_against_real_planner
    assert_equal 6, replay.run_file(TRACE)
    assert_empty @members
  end

  def test_detects_broken_implementation
    assert_raises(Quintable::Divergence) do
      replay("addAlice" => ->(_) {}).run_file(TRACE)
    end
  end

  def test_rejects_unknown_action_before_execution
    trace = JSON.parse(File.read(TRACE, encoding: "UTF-8"))
    trace.fetch("states").last["mbt::actionTaken"] = "unknown"
    assert_raises(Quintable::UnknownAction) { replay.run(trace) }
    assert_empty @members
  end

  def test_rejects_empty_trace
    assert_raises(Quintable::InvalidTrace) { replay.run("states" => []) }
  end

  def test_checks_initial_state
    assert_raises(Quintable::Divergence) do
      replay("init" => ->(_) { @members = ["alice"] }).run_file(TRACE)
    end
  end
  if ENV.key?("SCIMABLE_MBT_TRACE_DIR")
    def test_replays_fresh_quint_traces
      paths = Dir.glob(File.join(ENV.fetch("SCIMABLE_MBT_TRACE_DIR"), "trace_*.itf.json")).sort
      assert_equal 16, paths.size, "Expected all requested traces"
      actions = []
      paths.each do |path|
        setup
        trace = JSON.parse(File.read(path, encoding: "UTF-8"))
        states = trace.fetch("states")
        assert_operator states.length, :>, 1
        actions.concat(states.map { |state| state.fetch("mbt::actionTaken") })
        assert_equal states.length, replay.run(trace)
      end
      %w[init addAlice removeAlice rejectBob].each { |action| assert_includes actions, action }
      puts "Replayed #{paths.size} generated traces; observed #{actions.uniq.sort.join(', ')}"
    end
  end
end
