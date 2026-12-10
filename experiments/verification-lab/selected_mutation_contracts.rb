# frozen_string_literal: true
require_relative "dispatch_replay_test"
require_relative "security_lifecycle_replay_test"
DispatchReplayTest.cover Scimable::Provisioning
SecurityLifecycleReplayTest.cover Scimable::Authentication
SecurityLifecycleReplayTest.cover Scimable::GroupChanges
SecurityLifecycleReplayTest.cover Scimable::Protocol::UserWire

class SelectedContractsTest < Minitest::Test
  cover Scimable::Authentication
  cover Scimable::Provisioning
  cover Scimable::GroupChanges
  cover Scimable::Protocol::UserWire

  def test_every_dispatch_action_from_reference_witness
    driver = DispatchReplayTest::Driver.new
    %w[a/one a/two b/one].each do |scope|
      driver.init
      driver.request(scope)
      assert_equal "ok", driver.observe.fetch("state").fetch("outcome")
      assert_equal 1, driver.observe.fetch("state").fetch("writes").fetch(scope)
    end
  end

  def test_every_authentication_action_from_reference_witness
    driver = SecurityLifecycleReplayTest::AuthenticationDriver.new
    { nil => "unauthorized", "bad token" => "unauthorized", "unknown" => "unauthorized", "wrong" => "unauthorized", "failure" => "ioerror", "a" => "ok", "b" => "ok" }.each do |token, outcome|
      driver.authenticate(token)
      assert_equal outcome, driver.observe.fetch("state").fetch("outcome")
    end
  end

  def test_group_success_and_failure
    driver = SecurityLifecycleReplayTest::PatchDriver.new
    driver.init
    driver.group_patch("groupSuccess")
    assert_equal Set["alice"], driver.observe.fetch("state").fetch("members")
    driver.group_patch("groupRejectLate")
    assert_equal Set["alice"], driver.observe.fetch("state").fetch("members")
    assert_equal "invalid", driver.observe.fetch("state").fetch("groupOutcome")
    driver.group_patch("groupClear")
    assert_empty driver.observe.fetch("state").fetch("members")
  end

  def test_active_updates_and_clear
    driver = SecurityLifecycleReplayTest::ActiveDriver.new
    driver.init
    driver.command("setFalse")
    assert_equal %w[false false], driver.observe.fetch("state").values_at("assigned", "optional")
    driver.command("putOmitted")
    assert_equal %w[false false], driver.observe.fetch("state").values_at("assigned", "optional")
    driver.command("patchNull")
    assert_equal %w[false absent], driver.observe.fetch("state").values_at("assigned", "optional")
    driver.command("setTrue")
    assert_equal %w[true true], driver.observe.fetch("state").values_at("assigned", "optional")
  end
end
