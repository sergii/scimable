# frozen_string_literal: true

require "minitest/autorun"
require_relative "doorkeeper_credential_verifier"

class DoorkeeperCredentialVerifierTest < Minitest::Test
  # Protocol double, not an actual Doorkeeper token or database test.
  Token = Struct.new(:application_id, :resource_owner_id, :usable, :scopes, keyword_init: true) do
    def acceptable?(required)
      usable && required.all? { |scope| scopes.include?(scope) }
    end
  end

  class Tokens
    attr_reader :rows, :lookups
    attr_accessor :unavailable

    def initialize
      @rows = {}
      @lookups = 0
    end

    def by_token(credential)
      @lookups += 1
      raise IOError, "Synthetic provider outage" if unavailable

      rows[credential]
    end
  end

  def setup
    @tokens = Tokens.new
    @first = Token.new(application_id: 1, usable: true, scopes: ["scim"])
    @second = Token.new(application_id: 2, usable: true, scopes: ["scim"])
    @tokens.rows.merge!("fixture-one" => @first, "fixture-two" => @second)
    @bindings = { 1 => principal("a", "one", "integration:1"), 2 => principal("b", "two", "integration:2") }
    @binding_calls = 0
    verifier = Identity::DoorkeeperCredentialVerifier.new(access_tokens: @tokens, resolve_principal: ->(token) {
      @binding_calls += 1
      @bindings[token.application_id]
    })
    @auth = Scimable::Authentication.new(verify: verifier)
  end

  def principal(tenant, directory, actor)
    Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: tenant, directory_key: directory), actor_ref: actor)
  end

  def test_maps_valid_tokens_to_distinct_trusted_directories
    assert_same @bindings[1], @auth.call("fixture-one")
    assert_same @bindings[2], @auth.call("fixture-two")
    assert_equal 2, @tokens.lookups
    assert_equal 2, @binding_calls
  end

  def test_unknown_and_malformed_credentials_do_not_resolve_bindings
    assert_raises(Scimable::Unauthorized) { @auth.call("missing") }
    assert_raises(Scimable::Unauthorized) { @auth.call("invalid token") }
    assert_equal 1, @tokens.lookups
    assert_equal 0, @binding_calls
  end

  def test_expired_or_revoked_token_is_rechecked_on_next_request
    assert_same @bindings[1], @auth.call("fixture-one")
    @first.usable = false
    assert_raises(Scimable::Unauthorized) { @auth.call("fixture-one") }
    assert_equal 2, @tokens.lookups
    assert_equal 1, @binding_calls
  end

  def test_missing_scim_scope_is_rejected
    @first.scopes = ["read"]
    assert_raises(Scimable::Unauthorized) { @auth.call("fixture-one") }
    assert_equal 0, @binding_calls
  end

  def test_user_bound_or_applicationless_tokens_are_rejected
    @first.resource_owner_id = 123
    @second.application_id = nil
    %w[fixture-one fixture-two].each { |credential| assert_raises(Scimable::Unauthorized) { @auth.call(credential) } }
    assert_equal 0, @binding_calls
  end

  def test_disabled_binding_has_no_fallback_and_is_rechecked
    assert_same @bindings[1], @auth.call("fixture-one")
    @bindings.delete(1)
    assert_raises(Scimable::Unauthorized) { @auth.call("fixture-one") }
    assert_same @bindings[2], @auth.call("fixture-two")
    assert_equal 3, @binding_calls
  end

  def test_invalid_binding_result_is_rejected
    @bindings[1] = { tenant_key: "a", directory_key: "one" }
    assert_raises(Scimable::Unauthorized) { @auth.call("fixture-one") }
  end

  def test_provider_outage_is_not_treated_as_an_invalid_token
    @tokens.unavailable = true
    assert_raises(IOError) { @auth.call("fixture-one") }
    assert_equal 0, @binding_calls
  end

  def test_authentication_does_not_bypass_operation_policy
    gateway = Scimable::Provisioning.new(resolve_scope: @auth.method(:resolve_scope),
      authorize: ->(**) { false }, adapter: ->(**) { flunk "Unauthorized adapter invocation" })
    assert_raises(Scimable::Forbidden) { gateway.call(credential: "fixture-one", operation: :list) }
    assert_equal 1, @binding_calls
  end
end
