# frozen_string_literal: true

require "minitest/autorun"
require_relative "../lib/quintable/verification"

class VerificationTest < Minitest::Test
  def result(status: "ok", **overrides)
    JSON.generate({ stage: "verifying", main: "Counter", invariants: ["safe"], errors: [], status: status }.merge(overrides))
  end

  def trace(*values)
    JSON.generate("vars" => ["x"], "states" => values.each_with_index.map { |x, i| { "#meta" => { "index" => i }, "x" => x } })
  end

  def classify(**options)
    Quintable::Verification.classify(**{ backend: "tlc", main: "Counter", properties: ["safe"], exit_code: 0, result_json: result }.merge(options))
  end

  def test_pass_is_not_a_production_proof_or_bounded_check
    record = classify
    assert_equal "passed", record["status"]
    assert_equal "explicit_state", record["mode"]
    assert_nil record["max_steps"]
    bounded = classify(backend: "apalache", max_steps: 5)
    assert_equal "bounded_model_check", bounded["mode"]
    assert_equal 5, bounded["max_steps"]
  end

  def test_timeout_and_wrong_exit_never_pass
    [nil, 124, 137, 2, 1].each { |code| assert_equal "not_evaluated", classify(exit_code: code)["status"] }
  end

  def test_wrong_identity_or_errors_never_pass
    [result(main: "Other"), result(invariants: ["different"]), result(invariants: ["safe", "safe"]),
      result(errors: ["failure"]), result(stage: "parsing"), result(invariants: "safe"), "[]", "{}"].each do |json|
      assert_equal "not_evaluated", classify(result_json: json)["status"]
    end
  end

  def test_untraced_violation_is_not_a_trace
    record = classify(exit_code: 1, result_json: result(status: "violation", trace: [{}]))
    assert_equal "violation_untraced", record["status"]
    assert_equal 0, record["counterexample_states"]
  end

  def test_initial_state_violation_is_a_valid_witness
    record = classify(exit_code: 1, result_json: result(status: "violation"), trace_json: trace(-1))
    assert_equal "violation", record["status"]
    assert_equal 1, record["counterexample_states"]
    assert_equal "itf", record["trace_format"]
  end

  def test_malformed_trace_cannot_satisfy_gate
    ["{}", "[]", "{", trace, '{"vars":["x"],"states":[{"#meta":{"index":1},"x":0}]}',
      '{"vars":["x"],"states":[{"#meta":{"index":0},"y":0}]}',
      '{"vars":["x"],"states":[{"#meta":{"index":0},"x":{"#unknown":0}}]}'].each do |json|
      assert_equal "not_evaluated", classify(exit_code: 1, result_json: result(status: "violation"), trace_json: json)["status"]
    end
  end

  def test_trace_bound_and_disagreeing_lengths
    assert_equal "not_evaluated", classify(backend: "apalache", max_steps: 1, exit_code: 1,
      result_json: result(status: "violation"), trace_json: trace(0, 1, 2))["status"]
    assert_equal "not_evaluated", classify(exit_code: 1, result_json: result(status: "violation", trace: [{}]),
      trace_json: trace(0, 1))["status"]
  end

  def test_duplicate_result_keys_rejected
    assert_equal "not_evaluated", classify(result_json: '{"stage":"verifying","main":"Counter","invariants":["safe"],"errors":[],"status":"violation","status":"ok"}')["status"]
  end

  def test_unexpected_trace_on_success
    assert_equal "not_evaluated", classify(trace_json: trace(0))["status"]
  end

  def test_invalid_request
    [{backend: "other"}, {backend: "apalache"}, {max_steps: 5}, {properties: []}, {properties: ["safe", "safe"]}].each do |options|
      assert_raises(ArgumentError) { classify(**options) }
    end
  end
end
