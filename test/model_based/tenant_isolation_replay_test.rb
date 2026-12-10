# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/provisioning"
require_relative "../../tools/quintable/lib/quintable"

class TenantIsolationReplayTest < Minitest::Test
  SCOPES = { "AOne" => "a/one", "ATwo" => "a/two", "BOne" => "b/one" }.freeze
  ACTIONS = ["init", "deny", *%w[patch remove fetch create].product(SCOPES.keys).map(&:join)].freeze

  # Deliberately synthetic storage, with an optional scope-confusion negative control.
  class Driver
    def initialize(incorrect_scope: false)
      @incorrect_scope = incorrect_scope
      @scopes = SCOPES.values.to_h do |key|
        tenant, directory = key.split("/")
        [key, Scimable::Scope.new(tenant_key: tenant, directory_key: directory)]
      end
      @gateway = Scimable::Provisioning.new(
        resolve_scope: ->(credential) { @scopes[credential] },
        authorize: ->(**) { @allow },
        adapter: method(:dispatch)
      )
    end

    def init
      @rows = { "a/one" => { "shared" => "A1" }, "a/two" => { "shared" => "A2" }, "b/one" => { "shared" => "B1" } }
      @before = rows
      @scope = @result = ""
      @outcome = "initial"
    end

    def rows
      @rows.transform_values { |entries| entries.fetch("shared", "absent") }
    end

    def dispatch(scope:, operation:, resource_id:, payload:, query:)
      key = "#{scope.tenant_key}/#{scope.directory_key}"
      key = "a/one" if @incorrect_scope
      records = @rows.fetch(key)
      case operation
      when :fetch then records[resource_id]
      when :patch then records[resource_id] = "changed" if records.key?(resource_id)
      when :remove then records.delete(resource_id)
      when :create
        id = payload.fetch(:id)
        raise Scimable::Conflict if records.key?(id)
        records[id] = "created"
      else raise "Unexpected operation"
      end
    end

    def request(operation, scope, allow: true)
      @before = rows
      @scope = allow ? scope : ""
      @result = ""
      @allow = allow
      args = { credential: scope, operation: operation }
      args[:resource_id] = "shared" unless operation == :create
      # Untrusted payload hints must never select the storage partition.
      args[:payload] = { id: "shared", tenant_key: "untrusted", directory_key: "untrusted" } if %i[create patch].include?(operation)
      value = @gateway.call(**args)
      @outcome = operation == :fetch ? "read" : "ok"
      @result = value || "absent" if operation == :fetch
    rescue Scimable::Forbidden
      @outcome = "forbidden"
    rescue Scimable::Conflict
      @outcome = "conflict"
    end

    def observe
      { "state" => { "rows" => rows, "before" => @before, "scope" => @scope,
                     "result" => @result, "outcome" => @outcome } }
    end

    def runner
      actions = { "init" => ->(_) { init }, "deny" => ->(_) { request(:patch, "a/one", allow: false) } }
      %w[patch remove fetch create].each do |operation|
        SCOPES.each do |suffix, scope|
          actions[operation + suffix] = ->(_) { request(operation.to_sym, scope) }
        end
      end
      Quintable::Replay.new(actions: actions, observe: method(:observe))
    end
  end

  def test_colliding_ids_and_wrong_scope_negative_control
    driver = Driver.new
    driver.init
    driver.request(:patch, "a/two")
    assert_equal({ "a/one" => "A1", "a/two" => "changed", "b/one" => "B1" }, driver.rows)
    wrong = Driver.new(incorrect_scope: true)
    wrong.init
    wrong.request(:patch, "a/two")
    refute_equal driver.rows, wrong.rows
  end

  if ENV.key?("SCIMABLE_ISOLATION_TRACE_DIR")
    def test_generated_isolation_traces
      paths = Dir.glob(File.join(ENV.fetch("SCIMABLE_ISOLATION_TRACE_DIR"), "trace_*.itf.json")).sort
      assert_equal 32, paths.size
      actions = []
      states_count = 0
      paths.each do |path|
        trace = JSON.parse(File.read(path, encoding: "UTF-8"))
        states = trace.fetch("states")
        assert_operator states.size, :>, 1
        actions.concat(states.map { |state| state.fetch("mbt::actionTaken") })
        assert_equal states.size, Driver.new.runner.run(trace)
        states_count += states.size
      end
      assert_equal ACTIONS.sort, actions.uniq.sort
      assert_raises(Quintable::Divergence) do
        paths.each { |path| Driver.new(incorrect_scope: true).runner.run_file(path) }
      end
      puts "Tenant isolation: #{paths.size} traces, #{states_count} states, #{actions.tally}"
    end
  end
end
