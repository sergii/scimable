# frozen_string_literal: true

require "quint_driver"
require_relative "../../test/model_based/dispatch_replay_test"
require_relative "../../test/model_based/group_plan_replay_test"
require_relative "../../test/model_based/security_lifecycle_replay_test"
require_relative "../../test/model_based/tenant_isolation_replay_test"

# Experiment only: reuse the existing witnesses without a second implementation.
# The adapter deliberately accesses private Quintable internals; not a public API.
class CompatibilityDriver
  def initialize(witness)
    replay = witness.runner
    @actions = replay.instance_variable_get(:@actions)
    @observe = replay.instance_variable_get(:@observe)
  end

  def step(action, picks)
    @actions.fetch(action).call(picks)
  end

  def state
    @observe.call
  end
end

root = File.expand_path(ARGV.fetch(0))
models = {
  "dispatch" => DispatchReplayTest::Driver,
  "group_plan" => GroupPlanReplayTest::Driver,
  "authentication" => SecurityLifecycleReplayTest::AuthenticationDriver,
  "active_lifecycle" => SecurityLifecycleReplayTest::ActiveDriver,
  "patch_atomicity" => SecurityLifecycleReplayTest::PatchDriver,
  "tenant_isolation" => TenantIsolationReplayTest::Driver
}
models.each do |model, witness|
  paths = Dir.glob(File.join(root, model, "trace_*.itf.json")).sort
  abort "Expected 32 traces for #{model}" unless paths.size == 32
  states = paths.sum { |path| QuintDriver::Trace.replay(path, CompatibilityDriver.new(witness.new)).size }
  abort "Expected 992 states for #{model}" unless states == 992
  puts "#{model}: #{paths.size} traces, #{states} states"
end
