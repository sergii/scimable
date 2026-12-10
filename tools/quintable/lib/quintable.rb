# frozen_string_literal: true

require "json"
require "set" unless defined?(Set)

module Quintable
  VERSION = "0.0.1.alpha3"
  class InvalidTrace < StandardError; end
  class UnknownAction < StandardError; end
  class Divergence < StandardError; end

  module ITF
    module_function

    # JSON parsers on supported Ruby versions can otherwise silently accept
    # duplicate object keys, changing the meaning of a trace.
    class UniqueObject < Hash
      def []=(key, value)
        raise InvalidTrace, "Duplicate JSON object key #{key.inspect}" if key?(key)
        super
      end
    end

    def parse(text)
      # JSON.parse does not instantiate additions by default; JSON 3 removed the option.
      JSON.parse(text, object_class: UniqueObject, allow_duplicate_key: false)
    rescue JSON::ParserError => error
      raise InvalidTrace, error.message
    end

    def decode(value)
      case value
      when Array then value.map { |item| decode(item) }
      when Hash
        raise InvalidTrace, "ITF object keys must be strings" unless value.keys.all? { |key| key.is_a?(String) }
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
      when String, Integer, TrueClass, FalseClass, NilClass then value
      else raise InvalidTrace, "Unsupported ITF value type #{value.class}"
      end
    end

    def picks(record)
      raise InvalidTrace, "Invalid nondeterministic picks" unless record.is_a?(Hash)
      raise InvalidTrace, "Pick keys must be strings" unless record.keys.all? { |key| key.is_a?(String) }
      record.each_with_object({}) do |(key, option), result|
        unless option.is_a?(Hash) && option.size == 2 && option.key?("tag") && option.key?("value")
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
      raise ArgumentError, "Actions must be a Hash" unless actions.is_a?(Hash)
      @actions = actions.dup.freeze
      @observe = observe
      unless @actions.keys.all? { |key| key.is_a?(String) } &&
          @actions.values.all? { |handler| handler.respond_to?(:call) } &&
          @observe.respond_to?(:call)
        raise ArgumentError, "String action names and callable handlers required"
      end
    end

    def run_file(path)
      run(ITF.parse(File.read(path, encoding: "UTF-8")))
    end

    def run(trace)
      states = trace.is_a?(Hash) && trace["states"]
      raise InvalidTrace, "Nonempty states array required" unless states.is_a?(Array) && !states.empty?

      declared = trace["vars"] if trace.key?("vars")
      if trace.key?("vars")
        unless declared.is_a?(Array) && declared.all? { |key| key.is_a?(String) } && declared.uniq == declared && declared.include?(ACTION) && declared.include?(PICKS) && !declared.include?("#meta")
          raise InvalidTrace, "Invalid ITF variable declaration"
        end
        declared = declared - [ACTION, PICKS]
      end

      # Preflight every step before invoking any application action.
      steps = states.map.with_index do |state, index|
        unless state.is_a?(Hash) && state[ACTION].is_a?(String) && !state[ACTION].empty?
          raise InvalidTrace, "Invalid action metadata at step #{index}"
        end
        action = state.fetch(ACTION)
        raise InvalidTrace, "Invalid init action at step #{index}" unless (action == "init") == index.zero?
        expected = state.reject { |key, _| METADATA.include?(key) }
        raise InvalidTrace, "No observable state at step #{index}" if expected.empty?
        unless expected.keys.all? { |key| key.is_a?(String) } && (!declared || expected.keys.sort == declared.sort)
          raise InvalidTrace, "Observable variables differ from declaration at step #{index}"
        end
        if state.key?("#meta")
          meta = state["#meta"]
          unless meta.is_a?(Hash) && (!meta.key?("index") || meta["index"].eql?(index))
            raise InvalidTrace, "Invalid state index at step #{index}"
          end
        end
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
