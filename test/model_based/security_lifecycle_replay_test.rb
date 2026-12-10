# frozen_string_literal: true

require "minitest/autorun"
require "scimable/error"
require "scimable/scope"
require "scimable/authentication"
require "scimable/group_memberships"
require "scimable/group_changes"
require "scimable/protocol/user_wire"
require_relative "../../tools/quintable/lib/quintable"

class SecurityLifecycleReplayTest < Minitest::Test
  Wire = Scimable::Protocol::UserWire
  WireError = Scimable::Protocol::WireError

  class AuthenticationDriver
    ACTIONS = %w[init malformed absent unknown wrongType verifierFailure acceptA acceptB].freeze

    def initialize
      @principals = %w[a b].to_h do |key|
        scope = Scimable::Scope.new(tenant_key: key, directory_key: "one")
        [key, Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "actor-#{key}")]
      end
      @auth = Scimable::Authentication.new(verify: lambda do |token|
        @calls += 1
        raise IOError, "synthetic failure" if token == "failure"
        token == "wrong" ? true : @principals[token]
      end)
    end

    def init
      @calls = 0
      @scope = @actor = ""
      @outcome = "initial"
    end

    def authenticate(token)
      init
      principal = @auth.call(token)
      raise "Principal not immutable" unless principal.frozen? && principal.actor_ref.frozen? && principal.scope.frozen?
      @scope = "#{principal.scope.tenant_key}/#{principal.scope.directory_key}"
      @actor = principal.actor_ref
      @outcome = "ok"
    rescue Scimable::Unauthorized
      @outcome = "unauthorized"
    rescue IOError
      @outcome = "ioerror"
    end

    def observe
      { "state" => { "outcome" => @outcome, "calls" => @calls, "scope" => @scope, "actor" => @actor } }
    end

    def runner
      tokens = { "malformed" => "bad token", "absent" => nil, "unknown" => "unknown", "wrongType" => "wrong", "verifierFailure" => "failure", "acceptA" => "a", "acceptB" => "b" }
      actions = tokens.to_h { |action, token| [action, ->(_) { authenticate(token) }] }
      Quintable::Replay.new(actions: actions.merge("init" => ->(_) { init }), observe: method(:observe))
    end
  end

  class ActiveDriver
    ACTIONS = %w[init createOmitted putOmitted setTrue setFalse patchStringFalse putNull patchNull removeActive].freeze

    def init
      @rows = { false => { "id" => "u", "userName" => "Alice", "active" => true }, true => { "id" => "u", "userName" => "Alice" } }
      @outcomes = { false => "initial", true => "initial" }
    end

    def command(action)
      @rows.each_key do |optional|
        original = @rows.fetch(optional)
        before = Marshal.dump(original)
        begin
          body = { "schemas" => [Wire::USER], "userName" => "Alice" }
          case action
          when "createOmitted"
            @rows[optional] = Wire.replacement(body, allow_unassigned_active: optional).merge("id" => "u")
          when "putOmitted", "putNull"
            body["active"] = nil if action == "putNull"
            normalized = Wire.replacement(body, expected_id: "u", allow_unassigned_active: optional)
            @rows[optional] = Wire.apply_replacement(original, normalized, allow_unassigned_active: optional)
          else
            op = { "op" => "replace", "path" => "active" }
            case action
            when "setTrue" then op["value"] = true
            when "setFalse" then op["value"] = false
            when "patchStringFalse" then op["value"] = "FALSE"
            when "patchNull" then op["value"] = nil
            when "removeActive" then op["op"] = "remove"
            else raise "Unknown action"
            end
            normalized = Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => [op] }, allow_unassigned_active: optional)
            @rows[optional] = Wire.apply_patch(original, normalized, allow_unassigned_active: optional)
          end
          @outcomes[optional] = "ok"
        rescue WireError => error
          @outcomes[optional] = error.scim_type
        ensure
          raise "Input snapshot mutated" unless before == Marshal.dump(original)
          raise "Identity changed" unless @rows[optional].values_at("id", "userName") == %w[u Alice]
        end
      end
    end

    def status(optional)
      row = @rows.fetch(optional)
      return "absent" unless row.key?("active")
      raise "Invalid stored active" unless [true, false].include?(row["active"])
      row.fetch("active").to_s
    end

    def observe
      { "state" => { "assigned" => status(false), "optional" => status(true), "defaultOutcome" => @outcomes[false], "optionalOutcome" => @outcomes[true] } }
    end

    def runner
      actions = (ACTIONS - ["init"]).to_h { |action| [action, ->(_) { command(action) }] }
      Quintable::Replay.new(actions: actions.merge("init" => ->(_) { init }), observe: method(:observe))
    end
  end

  class PatchDriver
    ACTIONS = %w[init userSuccess userRejectEarly userRejectLate groupSuccess groupRejectLate groupClear].freeze

    def initialize
      @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
      @groups = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) { scope.equal?(@scope) && member_id == "alice" })
    end

    def init
      @user = { "id" => "u", "userName" => "alice", "active" => false, "name" => { "givenName" => "Alice" }, "emails" => [{ "type" => "work", "value" => "old@example.test" }] }
      @group = { id: "g", display_name: "Original", member_ids: [] }
      @outcome = @group_outcome = "initial"
    end

    def user_patch(action)
      original = @user
      before = Marshal.dump(original)
      ops = [{ "op" => "replace", "path" => "name.givenName", "value" => action == "userSuccess" ? "Updated" : "Rejected" }]
      path = case action
      when "userSuccess" then 'emails[type eq "work"].value'
      when "userRejectLate" then 'emails[type eq "missing"].value'
      when "userRejectEarly" then "id"
      else raise "Unknown action"
      end
      ops << { "op" => "replace", "path" => path, "value" => "new@example.test" }
      normalized = Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => ops }, expected_id: "u", profile_attributes: true)
      @user = Wire.apply_patch(original, normalized)
      @outcome = "ok"
    rescue WireError => error
      @outcome = error.scim_type
    ensure
      raise "User snapshot mutated" unless before == Marshal.dump(original)
      raise "User identity changed" unless @user.values_at("id", "userName", "active") == ["u", "alice", false]
    end

    def group_patch(action)
      original = @group
      before = Marshal.dump(original)
      ops = case action
      when "groupSuccess" then [{ display_name: "Updated" }, { add: ["alice"] }]
      when "groupRejectLate" then [{ display_name: "Rejected" }, { add: ["foreign"] }]
      when "groupClear" then [{ member_ids: [] }]
      else raise "Unknown action"
      end
      @group = @groups.patch(scope: @scope, original: original, payload: { operations: ops })
      @group_outcome = "ok"
    rescue Scimable::InvalidRequest
      @group_outcome = "invalid"
    ensure
      raise "Group snapshot mutated" unless before == Marshal.dump(original)
      raise "Group identity changed" unless @group.fetch(:id) == "g"
    end

    def observe
      { "state" => { "name" => @user.fetch("name").fetch("givenName"), "email" => @user.fetch("emails").first.fetch("value"), "outcome" => @outcome,
                     "groupName" => @group.fetch(:display_name), "members" => @group.fetch(:member_ids).to_set, "groupOutcome" => @group_outcome } }
    end

    def runner
      actions = (ACTIONS - ["init"]).to_h do |action|
        [action, ->(_) { action.start_with?("user") ? user_patch(action) : group_patch(action) }]
      end
      Quintable::Replay.new(actions: actions.merge("init" => ->(_) { init }), observe: method(:observe))
    end
  end

  def test_authentication_fails_closed
    driver = AuthenticationDriver.new
    driver.authenticate("bad token")
    assert_equal({ "state" => { "outcome" => "unauthorized", "calls" => 0, "scope" => "", "actor" => "" } }, driver.observe)
  end

  def test_put_omission_preserves_false
    driver = ActiveDriver.new
    driver.init
    driver.command("setFalse")
    driver.command("putOmitted")
    assert_equal %w[false false], driver.observe.fetch("state").values_at("assigned", "optional")
  end

  def test_late_patch_failure_preserves_both_snapshots
    driver = PatchDriver.new
    driver.init
    driver.user_patch("userRejectLate")
    driver.group_patch("groupRejectLate")
    assert_equal ["Alice", "old@example.test", "noTarget", "Original", Set.new, "invalid"], driver.observe.fetch("state").values_at("name", "email", "outcome", "groupName", "members", "groupOutcome")
  end

  if ENV.key?("SCIMABLE_SECURITY_TRACE_ROOT")
    { "authentication" => AuthenticationDriver, "active_lifecycle" => ActiveDriver, "patch_atomicity" => PatchDriver }.each do |model, driver_class|
      define_method("test_generated_#{model}") do
        paths = Dir.glob(File.join(ENV.fetch("SCIMABLE_SECURITY_TRACE_ROOT"), model, "trace_*.itf.json")).sort
        assert_equal Integer(ENV.fetch("SCIMABLE_SECURITY_TRACE_COUNT", "32")), paths.size
        actions = []
        states_count = 0
        paths.each do |path|
          trace = JSON.parse(File.read(path, encoding: "UTF-8"))
          states = trace.fetch("states")
          assert_operator states.size, :>, 1
          actions.concat(states.map { |state| state.fetch("mbt::actionTaken") })
          assert_equal states.size, driver_class.new.runner.run(trace)
          states_count += states.size
        end
        assert_equal driver_class::ACTIONS.sort, actions.uniq.sort
        puts "#{model}: #{paths.size} traces, #{states_count} states, #{actions.tally}"
      end
    end
  end
end
