# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class ScopeBindingTest < Minitest::Test
  def setup
    @scope = scope("tenant-a", "directory-1")
    @principal = Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "connector-1")
    @tokens = { "allowed" => @principal }
    @calls = []
    @authentication = Scimable::Authentication.new(verify: ->(token) { @calls << token; @tokens[token] })
  end

  def scope(tenant, directory)
    Scimable::Scope.new(tenant_key: tenant, directory_key: directory)
  end

  def test_matching_values_preserve_verified_principal
    bound = @authentication.bound_to(scope("tenant-a", "directory-1"))
    assert_same @principal, bound.call("allowed")
    assert_same @scope, bound.resolve_scope("allowed")
    assert_equal %w[allowed allowed], @calls
  end

  def test_cross_tenant_and_cross_directory_are_denied
    [scope("tenant-b", "directory-1"), scope("tenant-a", "directory-2")].each do |binding|
      error = assert_raises(Scimable::Forbidden) { @authentication.bound_to(binding).call("allowed") }
      assert_equal "Provisioning operation denied", error.message
    end
    assert_equal %w[allowed allowed], @calls
    assert_same @principal, @authentication.call("allowed")
  end

  def test_invalid_and_revoked_credentials_fail_before_binding
    bound = @authentication.bound_to(scope("tenant-b", "directory-2"))
    assert_raises(Scimable::Unauthorized) { bound.call("invalid token") }
    assert_empty @calls
    @tokens.clear
    assert_raises(Scimable::Unauthorized) { bound.call("allowed") }
    assert_equal ["allowed"], @calls
  end

  def test_invalid_binding_configuration_is_rejected
    [nil, false, {}, "tenant", Class.new(Scimable::Scope).new(tenant_key: "a", directory_key: "b")].each do |value|
      assert_raises(ArgumentError) { @authentication.bound_to(value) }
    end
    assert_empty @calls
  end

  def test_bound_verifier_checks_every_request_and_cannot_relax_another_binding
    bound = @authentication.bound_to(@scope)
    assert_same @principal, bound.call("allowed")
    @tokens["allowed"] = Scimable::AuthenticatedPrincipal.new(scope: scope("tenant-a", "directory-2"), actor_ref: "connector-1")
    assert_raises(Scimable::Forbidden) { bound.call("allowed") }
    assert_raises(Scimable::Forbidden) { bound.bound_to(scope("tenant-a", "directory-2")).call("allowed") }
    assert_equal %w[allowed allowed allowed], @calls
  end
end
