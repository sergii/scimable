# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/quintable"

class QuintableTest < Minitest::Test
  def test_decodes_nested_values_without_losing_integer_precision
    raw = { "#map" => [["a", { "#set" => [{ "#bigint" => "9007199254740993" }, 0] }]] }
    assert_equal({ "a" => Set[9007199254740993, 0] }, Quintable::ITF.decode(raw))
    assert_equal [1, "x"], Quintable::ITF.decode({ "#tup" => [1, "x"] })
  end

  def test_rejects_unknown_and_malformed_tags
    [{ "#unknown" => [] }, { "#bigint" => "1.5" }, { "#map" => [[1, 2], [1, 3]] },
     { "#set" => [1, 1] }, { "#tup" => 1 }, { "#bigint" => "1", "other" => true }].each do |value|
      assert_raises(Quintable::InvalidTrace) { Quintable::ITF.decode(value) }
    end
  end

  def test_decodes_only_present_picks
    raw = { "x" => { "tag" => "Some", "value" => { "#bigint" => "0" } },
            "y" => { "tag" => "None", "value" => { "#tup" => [] } } }
    assert_equal({ "x" => 0 }, Quintable::ITF.picks(raw))
    assert_raises(Quintable::InvalidTrace) { Quintable::ITF.picks({ "x" => 1 }) }
  end

  def trace
    { "states" => [step("init", 0), step("deposit", 3, "amount" => { "tag" => "Some", "value" => { "#bigint" => "3" } })] }
  end

  def step(action, balance, picks = {})
    { "mbt::actionTaken" => action, "mbt::nondetPicks" => picks, "balance" => { "#bigint" => balance.to_s } }
  end

  def runner(broken: false)
    @balance = nil
    actions = { "init" => ->(_) { @balance = 0 }, "deposit" => ->(picks) { @balance += picks.fetch("amount") unless broken } }
    Quintable::Replay.new(actions: actions, observe: -> { { "balance" => @balance } })
  end

  def test_replays_independent_bank_example
    assert_equal 2, runner.run(trace)
    assert_equal 3, @balance
  end

  def test_detects_mutant
    assert_raises(Quintable::Divergence) { runner(broken: true).run(trace) }
  end

  def test_preflight_rejects_malformed_later_step_before_init
    input = trace
    input.fetch("states").last["balance"] = { "#bad" => 3 }
    assert_raises(Quintable::InvalidTrace) { runner.run(input) }
    assert_nil @balance
  end
end
