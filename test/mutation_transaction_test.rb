# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "scimable/mutation_transaction"

class MutationTransactionTest < Minitest::Test
  def setup
    @state = []
    @events = []
    @context = { scope: Object.new.freeze, resource_type: :user, operation: :create, resource_id: nil }
  end

  def transaction(commit_failure: false)
    ->(**context, &work) do
      assert_equal @context, context
      original = @state.dup
      @events << :begin
      begin
        result = work.call
        raise IOError, "commit failed" if commit_failure
        @events << :commit
        result
      rescue StandardError
        @state.replace(original)
        @events << :rollback
        raise
      end
    end
  end

  def run_mutation(unit, &block)
    Scimable::MutationTransaction.new(unit).call(**@context, &block)
  end

  def test_success_returns_eager_response_after_commit
    response = run_mutation(transaction) do
      @state << "new"
      @events << :serialize
      [201, {}, [JSON.generate(@state)]]
    end
    assert_equal [201, {}, ['["new"]']], response
    assert_equal ["new"], @state
    assert_equal %i[begin serialize commit], @events
  end

  def test_serialization_failure_rolls_back
    assert_raises(JSON::GeneratorError) do
      run_mutation(transaction) do
        @state << "new"
        @events << :serialize
        JSON.generate(Float::NAN)
      end
    end
    assert_empty @state
    assert_equal %i[begin serialize rollback], @events
  end

  def test_commit_failure_never_returns_success
    assert_raises(IOError) do
      run_mutation(transaction(commit_failure: true)) do
        @state << "new"
        [201, {}, ["serialized"]]
      end
    end
    assert_empty @state
    assert_equal %i[begin rollback], @events
  end

  def test_legacy_mode_does_not_wrap
    result = Object.new
    assert_same result, run_mutation(nil) { result }
    assert_empty @events
  end

  def test_rejects_non_callable
    [false, 1, {}].each do |value|
      assert_raises(ArgumentError) { Scimable::MutationTransaction.new(value) }
    end
  end

  def test_rejects_skipped_work
    assert_raises(TypeError) { run_mutation(->(**, &) { :ok }) { flunk "Unexpected work" } }
  end

  def test_rejects_swallowed_failure
    swallowing = ->(**, &work) { work.call rescue nil }
    assert_raises(TypeError) { run_mutation(swallowing) { raise IOError, "failure" } }
  end

  def test_rejects_replaced_result
    assert_raises(TypeError) { run_mutation(->(**, &work) { work.call.dup }) { [201, {}, []] } }
  end

  def test_rejects_duplicate_yield_even_if_host_swallows_guard
    duplicate = ->(**, &work) do
      result = work.call
      begin
        work.call
      rescue TypeError
        result
      end
    end
    assert_raises(TypeError) { run_mutation(duplicate) { @state << "once"; Object.new } }
    assert_equal ["once"], @state
  end

  def test_rejects_late_and_cross_fiber_invocation
    saved = nil
    assert_raises(TypeError) { run_mutation(->(**, &work) { saved = work; nil }) { flunk "Late work" } }
    assert_raises(TypeError) { saved.call }
    assert_raises(TypeError) do
      run_mutation(->(**, &work) { Fiber.new { work.call }.resume }) { flunk "Cross-fiber work" }
    end
  end
end
