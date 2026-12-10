# frozen_string_literal: true

require "json"
require "set"

module Quintable
  VERSION = "0.0.1.alpha2"
  class InvalidTrace < StandardError; end
  class UnknownAction < StandardError; end
  class Divergence < StandardError; end

  module ITF
    module_function

    def decode(value)
      case value
      when Array then value.map { |item| decode(item) }
      when Hash
        tags = value.keys.grep(/^#/)
        return value.transform_values { |item| decode(item) } if tags.empty?
        raise InvalidTrace, "Invalid ITF tag shape" unless value.size == 1

        tag = tags.first
        payload = value.fetch(tag)
        case tag
        when "#bigint"
          raise InvalidTrace, "Invalid bigint" unless payload.is_a?(String) && /\A-?(0|[1-9][0-9]*)\z/.match?(payload)
          Integer(payload, 10)
        when "#tup", "#set"
          raise InvalidTrace, "Invalid collection" unless payload.is_a?(Array)
          items = payload.map { |item| decode(item) }
          return items if tag == "#tup"
          raise InvalidTrace, "Duplicate set member" unless items.uniq.size == items.size
          Set.new(items)
        when "#map"
          raise InvalidTrace, "Invalid map" unless payload.is_a?(Array)
          payload.each_with_object({}) do |entry, map|
            raise InvalidTrace, "Invalid map entry" unless entry.is_a?(Array) && entry.size == 2
            key, item = entry.map { |part| decode(part) }
            raise InvalidTrace, "Duplicate map key" if map.key?(key)
            map[key] = item
          end
        else
          raise InvalidTrace, "Unsupported ITF tag #{tag}"
        end
      else value
      end
    end

    def picks(record)
      raise InvalidTrace, "Invalid nondeterministic picks" unless record.is_a?(Hash)
      record.each_with_object({}) do |(key, option), result|
        unless option.is_a?(Hash) && option.keys.sort == %w[tag value]
          raise InvalidTrace, "Invalid pick option for #{key}"
        end
        case option.fetch("tag")
        when "Some" then result[key] = decode(option.fetch("value"))
        when "None"
          raise InvalidTrace, "Invalid None value" unless option.fetch("value") == { "#tup" => [] }
        else raise InvalidTrace, "Unknown pick option for #{key}"
        end
      end
    end
  end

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
      states = trace.is_a?(Hash) && trace["states"]
      raise InvalidTrace, "Nonempty states array required" unless states.is_a?(Array) && !states.empty?

      # Preflight every step before invoking any application action.
      steps = states.map.with_index do |state, index|
        unless state.is_a?(Hash) && state[ACTION].is_a?(String) && !state[ACTION].empty?
          raise InvalidTrace, "Invalid action metadata at step #{index}"
        end
        action = state.fetch(ACTION)
        raise InvalidTrace, "Invalid init action at step #{index}" unless (action == "init") == index.zero?
        expected = state.reject { |key, _| METADATA.include?(key) }
        raise InvalidTrace, "No observable state at step #{index}" if expected.empty?
        handler = @actions.fetch(action) { raise UnknownAction, "Unregistered action #{action.inspect} at step #{index}" }
        [action, handler, ITF.picks(state[PICKS]), ITF.decode(expected)]
      end

      steps.each_with_index do |(action, handler, picks, expected), index|
        handler.call(picks)
        actual = @observe.call
        unless expected.eql?(actual)
          raise Divergence, "Step #{index} (#{action}): expected #{expected.inspect}, got #{actual.inspect}"
        end
      end
      steps.length
    end
  end
end
