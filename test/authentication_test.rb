# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class AuthenticationTest < Minitest::Test
  parallelize_me!

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "directory-1")
    @calls = []
  end

  def principal(scope: @scope, actor_ref: "connector-1")
    Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: actor_ref)
  end

  def authenticator(result)
    Scimable::Authentication.new(verify: ->(credential) { @calls << credential; result })
  end

  def test_principal_is_immutable_and_detaches_actor_reference
    actor = String.new("connector-1")
    identity = principal(actor_ref: actor)
    actor.replace("changed")
    assert_same @scope, identity.scope
    assert_equal "connector-1", identity.actor_ref
    assert identity.frozen?
    assert identity.actor_ref.frozen?
    refute actor.frozen?
  end

  def test_principal_requires_exact_scope_and_opaque_actor_reference
    [nil, {}, "tenant", Class.new(Scimable::Scope).new(tenant_key: "a", directory_key: "b")].each do |scope|
      assert_raises(Scimable::InvalidRequest) { principal(scope: scope) }
    end
    [nil, "", " ", "a@b.invalid", "a\n", "x" * 129, 1, "\xFF".b.force_encoding("UTF-8")].each do |actor|
      assert_raises(Scimable::InvalidRequest) { principal(actor_ref: actor) }
    end
  end

  def test_verifier_must_be_callable
    [nil, {}, true].each do |value|
      assert_raises(ArgumentError) { Scimable::Authentication.new(verify: value) }
    end
  end

  def test_valid_credential_returns_only_verified_principal
    identity = principal
    auth = authenticator(identity)
    assert_same identity, auth.call("opaque+/._~-token==")
    assert_equal ["opaque+/._~-token=="], @calls
    assert_equal [:actor_ref, :compatibility_profile, :scope], identity.instance_variables.map { |name| name.to_s.delete_prefix("@").to_sym }.sort
    refute_includes identity.inspect, "opaque+/._~-token=="
  end

  def test_malformed_bearer_credentials_never_reach_verifier
    auth = authenticator(principal)
    [nil, "", " ", "Bearer token", "x\ny", "x\0y", "x,y", "=x", "x=y", "é", "\xFF".b.force_encoding("UTF-8"), 42, @scope].each do |credential|
      error = assert_raises(Scimable::Unauthorized) { auth.call(credential) }
      assert_equal "Provisioning authentication required", error.message
    end
    assert_empty @calls
  end

  def test_non_principal_results_fail_closed_without_echoing_credentials
    [nil, false, true, @scope, { scope: @scope }, Class.new(Scimable::AuthenticatedPrincipal).new(scope: @scope, actor_ref: "actor")].each do |result|
      error = assert_raises(Scimable::Unauthorized) { authenticator(result).call("sensitive-token") }
      assert_equal "Provisioning authentication required", error.message
      refute_includes error.message, "sensitive-token"
    end
  end

  def test_verifier_outage_is_not_a_success_or_an_invalid_token
    auth = Scimable::Authentication.new(verify: ->(_) { raise IOError, "Verifier unavailable" })
    assert_raises(IOError) { auth.call("token") }
  end

  def test_rotation_and_revocation_are_host_owned_and_checked_on_every_call
    identity = principal
    tokens = { "old" => identity }
    auth = Scimable::Authentication.new(verify: ->(token) { @calls << token; tokens[token] })
    assert_same identity, auth.call("old")
    tokens.delete("old")
    tokens["new"] = identity
    assert_raises(Scimable::Unauthorized) { auth.call("old") }
    assert_same identity, auth.call("new")
    tokens.clear
    assert_raises(Scimable::Unauthorized) { auth.call("new") }
    assert_equal %w[old old new new], @calls
  end

  def test_existing_dispatcher_can_use_scope_bridge_without_trusting_payload
    auth = authenticator(principal)
    dispatched = []
    gateway = Scimable::Provisioning.new(
      resolve_scope: auth.method(:resolve_scope),
      authorize: ->(scope:, **) { scope.equal?(@scope) },
      adapter: ->(**args) { dispatched << args; :ok }
    )
    assert_equal :ok, gateway.call(credential: "valid", operation: :create, payload: { tenant_key: "other" })
    assert_same @scope, dispatched.first.fetch(:scope)
    assert_equal ["valid"], @calls
    assert_raises(Scimable::Unauthorized) { gateway.call(credential: "", operation: :list) }
    assert_equal 1, dispatched.size
  end

  def test_authentication_does_not_grant_authorization
    auth = authenticator(principal)
    gateway = Scimable::Provisioning.new(
      resolve_scope: auth.method(:resolve_scope),
      authorize: ->(**) { false },
      adapter: ->(**) { flunk "Unauthorized adapter call" }
    )
    assert_raises(Scimable::Forbidden) { gateway.call(credential: "valid", operation: :list) }
    assert_equal ["valid"], @calls
  end
end
