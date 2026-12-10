# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"
require_relative "../../tools/quintable/lib/quintable"

class GroupPlanReplayTest < Minitest::Test
  ACTIONS = %w[init addAlice addCarol removeAlice replaceBoth clear rejectForeign rejectConflict rejectMixed].freeze

  class Driver
    def initialize
      @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
      @planner = Scimable::GroupMemberships.new(resolve_member: ->(scope:, member_id:) { scope.equal?(@scope) && %w[alice carol].include?(member_id) })
    end

    def init
      @members = []
      @added = @removed = []
      @outcome = "initial"
    end

    def change(**arguments)
      previous = @members.dup
      plan = @planner.plan(scope: @scope, current: @members, **arguments)
      raise "Input mutated" unless @members == previous
      raise "Plan not immutable" unless plan.frozen? && [plan.member_ids, plan.added, plan.removed].all?(&:frozen?)
      @members, @added, @removed = plan.member_ids, plan.added, plan.removed
      @outcome = "ok"
    rescue Scimable::InvalidRequest
      raise "Input mutated on rejection" unless @members == previous
      @added = @removed = []
      @outcome = "invalid"
    end

    def observe
      raise "Duplicate members or deltas" unless [@members, @added, @removed].all? { |list| list.uniq == list }
      { "state" => { "members" => @members.to_set, "added" => @added.to_set,
                     "removed" => @removed.to_set, "outcome" => @outcome } }
    end

    def runner
      Quintable::Replay.new(actions: {
        "init" => ->(_) { init },
        "addAlice" => ->(_) { change(add: ["alice", "alice"]) },
        "addCarol" => ->(_) { change(add: ["carol"]) },
        "removeAlice" => ->(_) { change(remove: ["alice"]) },
        "replaceBoth" => ->(_) { change(replace: %w[alice carol]) },
        "clear" => ->(_) { change(replace: []) },
        "rejectForeign" => ->(_) { change(add: %w[alice foreign]) },
        "rejectConflict" => ->(_) { change(add: ["alice"], remove: ["alice"]) },
        "rejectMixed" => ->(_) { change(add: ["alice"], replace: []) }
      }, observe: method(:observe))
    end
  end

  def test_rejected_mixed_command_preserves_members
    driver = Driver.new
    driver.init
    driver.change(add: ["carol"])
    driver.change(add: ["alice"], replace: [])
    assert_equal({ "state" => { "members" => Set["carol"], "added" => Set.new,
                                "removed" => Set.new, "outcome" => "invalid" } }, driver.observe)
  end

  if ENV.key?("SCIMABLE_GROUP_PLAN_TRACE_DIR")
    def test_generated_group_plan_traces
      paths = Dir.glob(File.join(ENV.fetch("SCIMABLE_GROUP_PLAN_TRACE_DIR"), "trace_*.itf.json")).sort
      assert_equal Integer(ENV.fetch("SCIMABLE_GROUP_PLAN_TRACE_COUNT", "32")), paths.size
      actions = []
      states_count = 0
      paths.each do |path|
        trace = JSON.parse(File.read(path, encoding: "UTF-8"))
        states = trace.fetch("states")
        actions.concat(states.map { |state| state.fetch("mbt::actionTaken") })
        assert_operator states.size, :>, 1
        assert_equal states.size, Driver.new.runner.run(trace)
        states_count += states.size
      end
      assert_equal ACTIONS.sort, actions.uniq.sort
      puts "Group plan: #{paths.size} traces, #{states_count} states, #{actions.tally}"
    end
  end
end
