# frozen_string_literal: true

require "json"

module QuintConnect
  class InvalidTrace < StandardError; end
  class UnknownAction < StandardError; end
  class Divergence < StandardError; end

  # A deliberately small offline ITF replay kernel. No application dependencies.
  class Replay
    ACTION = "mbt::actionTaken"
    PICKS = "mbt::nondetPicks"
    METADATA = ["#meta", ACTION, PICKS].freeze

    def initialize(actions:, observe:)
      @actions = actions.dup.freeze
      @observe = observe
      unless @actions.keys.all? { |key| key.is_a?(String) } &&
          @actions.values.all? { |handler| handler.respond_to?(:call) } &&
          @observe.respond_to?(:call)
        raise ArgumentError, "String action names and callable handlers required"
      end
    end

    def run_file(path)
      run(JSON.parse(File.read(path)))
    rescue JSON::ParserError => error
      raise InvalidTrace, error.message
    end

    def run(trace)
      steps = trace.is_a?(Hash) && trace["states"]
      unless steps.is_a?(Array) && !steps.empty?
        raise InvalidTrace, "Nonempty states array required"
      end

      # Validate the entire input before executing any application action.
      prepared = steps.map.with_index do |state, index|
        unless state.is_a?(Hash) && state[ACTION].is_a?(String) &&
            !state[ACTION].empty? && state[PICKS].is_a?(Hash)
          raise InvalidTrace, "Invalid MBT metadata at step #{index}"
        end
        action = state.fetch(ACTION)
        if (index.zero? && action != "init") || (!index.zero? && action == "init")
          raise InvalidTrace, "Invalid init action at step #{index}"
        end
        expected = state.reject { |key, _| METADATA.include?(key) }
        raise InvalidTrace, "No observable state at step #{index}" if expected.empty?
        handler = @actions.fetch(action) do
          raise UnknownAction, "Unregistered action #{action.inspect} at step #{index}"
        end
        [action, handler, state.fetch(PICKS), expected]
      end

      prepared.each_with_index do |(action, handler, picks, expected), index|
        handler.call(picks)
        actual = @observe.call
        unless expected.eql?(actual)
          raise Divergence, "Step #{index} (#{action}): expected #{expected.inspect}, got #{actual.inspect}"
        end
      end
      prepared.length
    end
  end
end
