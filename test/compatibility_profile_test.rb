# frozen_string_literal: true

require "minitest/autorun"
require "scimable"
require "scimable/protocol/user_wire"

class CompatibilityProfileTest < Minitest::Test
  Wire = Scimable::Protocol::UserWire

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
  end

  def test_profile_is_explicit_immutable_and_legacy_default_is_preserved
    assert_equal :legacy, Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "actor").compatibility_profile
    %i[legacy strict_rfc entra_id okta].each do |profile|
      principal = Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "actor", compatibility_profile: profile)
      auth = Scimable::Authentication.new(verify: ->(_) { principal }).bound_to(@scope)
      assert_same principal, auth.call("token")
      assert_equal profile, principal.compatibility_profile
      assert principal.frozen?
    end
    [nil, "entra_id", :unknown, true, {}].each do |profile|
      assert_raises(Scimable::InvalidRequest) do
        Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "actor", compatibility_profile: profile)
      end
    end
  end

  def test_boolean_normalization_can_be_disabled_without_disabling_valid_patch
    [{ "op" => "replace", "path" => "active", "value" => "False" },
     { "op" => "replace", "value" => { "active" => "True" } }].each do |operation|
      document = { "schemas" => [Wire::PATCH], "Operations" => [operation] }
      assert_raises(Scimable::Protocol::WireError) { Wire.patch(document, accept_string_active: false) }
      normalized = Wire.patch(document, accept_string_active: true)
      assert_includes [true, false], normalized.fetch(:operations).first.fetch("value")
    end
    document = { "schemas" => [Wire::PATCH], "Operations" => [{ "op" => "replace", "path" => "active", "value" => false }] }
    assert_equal false, Wire.patch(document, accept_string_active: false).fetch(:operations).first.fetch("value")
    assert_raises(ArgumentError) { Wire.patch(document, accept_string_active: "true") }
  end
end
