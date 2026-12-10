# frozen_string_literal: true

require "quint_driver"
require "quint_driver/hegel"
require "scimable/error"
require "scimable/scope"
require "scimable/group_memberships"

class MembershipDriver
  attr_reader :calls

  def initialize(mutant: false)
    @mutant = mutant
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @planner = Scimable::GroupMemberships.new(resolve_member: ->(scope:, member_id:) { scope.equal?(@scope) && member_id == "alice" })
  end

  def step(action, _picks)
    case action
    when "init" then @members = []
    when "addAlice" then change(add: ["alice"]) unless @mutant
    when "removeAlice" then change(remove: ["alice"])
    when "rejectBob"
      begin
        change(add: ["bob"])
      rescue Scimable::InvalidRequest
        return
      end
      raise "Foreign member accepted"
    else raise "Unknown action #{action}"
    end
  end

  def change(**changes)
    @members = @planner.plan(scope: @scope, current: @members, **changes).member_ids
  end

  def state
    raise "Unexpected member" unless [[], ["alice"]].include?(@members)
    { "member" => @members.include?("alice") }
  end
end

model = File.expand_path("../../formal/quint/group_membership.qnt", __dir__)
mutant = ENV["MUTANT"] == "1"
if ARGV.include?("--machine")
  spec = QuintDriver::Spec.new(model, main: "GroupMembership")
  machine = QuintDriver.machine(spec, driver: -> { MembershipDriver.new(mutant: mutant) })
  Hegel.test(test_cases: 100, derandomize: true, show_statistics: true) do |tc|
    Hegel::Stateful.run(machine.new, tc)
  end
  puts "Hegel machine passed"
else
  paths = ARGV.sort
  abort "No trace files" if paths.empty?
  states = paths.sum { |path| QuintDriver::Trace.replay(path, MembershipDriver.new(mutant: mutant)).size }
  puts "quint_driver replay: #{paths.size} traces, #{states} states"
end
