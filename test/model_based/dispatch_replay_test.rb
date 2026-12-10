# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/provisioning"
require_relative "../../tools/quintable/lib/quintable"

class DispatchReplayTest < Minitest::Test
  ACTIONS = %w[init unknownCredential malformedRequest deny truthyDeny writeAOne writeATwo writeBOne].freeze

  class Driver
    def initialize(gateway_class: Scimable::Provisioning)
      @scopes = %w[a/one a/two b/one].to_h do |key|
        tenant, directory = key.split("/")
        [key, Scimable::Scope.new(tenant_key: tenant, directory_key: directory)]
      end
      @gateway = gateway_class.new(
        resolve_scope: ->(credential) { @calls << "resolve"; @scopes[credential] },
        authorize: lambda do |scope:, **|
          @calls << "authorize"
          @scope = scope_key(scope)
          @decision
        end,
        adapter: lambda do |scope:, **|
          @calls << "adapter"
          @writes[scope_key(scope)] += 1
        end
      )
    end

    def init
      @calls = []
      @scope = ""
      @outcome = "initial"
      @writes = @scopes.keys.to_h { |key| [key, 0] }
    end

    def request(credential, decision: true, valid: true)
      @calls = []
      @scope = ""
      @decision = decision
      # Every scope uses the same resource ID and untrusted scope hints.
      @gateway.call(credential: credential, operation: :patch,
                    resource_id: valid ? "shared" : nil,
                    payload: { tenant_key: "untrusted", directory_key: "untrusted" })
      @outcome = "ok"
    rescue Scimable::Unauthorized
      @outcome = "unauthorized"
    rescue Scimable::InvalidRequest
      @outcome = "invalid"
    rescue Scimable::Forbidden
      @outcome = "forbidden"
    end

    def observe
      { "state" => { "outcome" => @outcome, "calls" => @calls.dup,
                     "scope" => @scope, "writes" => @writes.dup } }
    end

    def runner
      Quintable::Replay.new(actions: {
        "init" => ->(_) { init },
        "unknownCredential" => ->(_) { request("unknown") },
        "malformedRequest" => ->(_) { request("a/one", valid: false) },
        "deny" => ->(_) { request("a/one", decision: false) },
        "truthyDeny" => ->(_) { request("a/one", decision: "true") },
        "writeAOne" => ->(_) { request("a/one") },
        "writeATwo" => ->(_) { request("a/two") },
        "writeBOne" => ->(_) { request("b/one") }
      }, observe: method(:observe))
    end

    private

    def scope_key(scope)
      "#{scope.tenant_key}/#{scope.directory_key}"
    end
  end

  def test_truthy_authorization_is_not_permission
    driver = Driver.new
    driver.init
    driver.request("a/one", decision: "true")
    assert_equal({ "state" => { "outcome" => "forbidden", "calls" => %w[resolve authorize],
                                "scope" => "a/one", "writes" => { "a/one" => 0, "a/two" => 0, "b/one" => 0 } } }, driver.observe)
  end

  if ENV.key?("SCIMABLE_DISPATCH_TRACE_DIR")
    def test_generated_dispatch_traces
      paths = Dir.glob(File.join(ENV.fetch("SCIMABLE_DISPATCH_TRACE_DIR"), "trace_*.itf.json")).sort
      assert_equal Integer(ENV.fetch("SCIMABLE_DISPATCH_TRACE_COUNT", "32")), paths.size
      actions = []
      states_count = 0
      paths.each do |path|
        trace = JSON.parse(File.read(path, encoding: "UTF-8"))
        states = trace.fetch("states")
        actions.concat(states.map { |state| state.fetch("mbt::actionTaken") })
        assert_operator states.size, :>, 1
        assert_equal states.size, Driver.new.runner.run(trace)
        states_count += states.size
      end
      assert_equal ACTIONS.sort, actions.uniq.sort
      puts "Dispatch: #{paths.size} traces, #{states_count} states, #{actions.tally}"
    end
  end
end
