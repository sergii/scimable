# frozen_string_literal: true

require_relative "../quintable"

module Quintable
  # Normalizes Quint 0.35.0 output. This is not an independent checker,
  # a trace replayer, or an attestation of the executable/model identity.
  module Verification
    module_function

    def classify(backend:, main:, properties:, exit_code:, result_json:, trace_json: nil, max_steps: nil)
      unless %w[tlc apalache].include?(backend) && main.is_a?(String) && !main.empty? &&
          names?(properties) && (backend == "tlc" ? max_steps.nil? : max_steps.is_a?(Integer) && max_steps.positive?)
        raise ArgumentError, "Invalid verification request"
      end
      base = { "backend" => backend, "main" => main, "properties" => properties.dup,
        "mode" => backend == "tlc" ? "explicit_state" : "bounded_model_check",
        "max_steps" => max_steps, "exit_code" => exit_code, "counterexample_states" => 0,
        "trace_format" => nil }
      return base.merge("status" => "not_evaluated", "reason" => "timeout_or_killed") if exit_code.nil? || [124, 137].include?(exit_code)

      result = ITF.parse(result_json || "{}")
      unless result.is_a?(Hash) && result["stage"] == "verifying" &&
          result["main"] == main && names?(result["invariants"]) &&
          result["invariants"].sort == properties.sort && result["errors"] == []
        return base.merge("status" => "not_evaluated", "reason" => "result_contract_mismatch")
      end

      if exit_code == 0 && result["status"] == "ok" && trace_json.nil? && !result.key?("trace")
        return base.merge("status" => "passed", "reason" => nil)
      end
      unless exit_code == 1 && result["status"] == "violation"
        return base.merge("status" => "not_evaluated", "reason" => "exit_status_mismatch")
      end
      if trace_json.nil?
        # An AST or message alone is not an exported ITF witness.
        return base.merge("status" => "violation_untraced", "reason" => "no_itf")
      end
      count = itf_count(ITF.parse(trace_json))
      if backend == "apalache" && count > max_steps + 1
        raise InvalidTrace, "Trace exceeds requested bound"
      end
      if result.key?("trace") && (!result["trace"].is_a?(Array) || result["trace"].length != count)
        raise InvalidTrace, "Structured and ITF trace lengths disagree"
      end
      base.merge("status" => "violation", "reason" => nil,
        "counterexample_states" => count, "trace_format" => "itf")
    rescue InvalidTrace, JSON::ParserError => error
      base.merge("status" => "not_evaluated", "reason" => "invalid_evidence", "error" => error.message)
    end

    def names?(value)
      value.is_a?(Array) && !value.empty? &&
        value.all? { |name| name.is_a?(String) && !name.empty? } && value.uniq == value
    end

    def itf_count(trace)
      unless trace.is_a?(Hash) && names?(trace["vars"]) && !trace["vars"].include?("#meta") &&
          trace["states"].is_a?(Array) && !trace["states"].empty?
        raise InvalidTrace, "Invalid ITF envelope"
      end
      trace["states"].each_with_index do |state, index|
        unless state.is_a?(Hash) && (state.keys - ["#meta"]).sort == trace["vars"].sort &&
            state["#meta"].is_a?(Hash) && state["#meta"]["index"].eql?(index)
          raise InvalidTrace, "Invalid ITF state at index #{index}"
        end
        ITF.decode(state.reject { |key, _| key == "#meta" })
      end
      trace["states"].length
    end
  end
end
