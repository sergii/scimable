# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class ScimableTest < Minitest::Test
  parallelize_me!

  def test_version_is_a_prerelease
    assert Gem::Version.new(Scimable::VERSION).prerelease?
  end

  def test_scope_requires_both_keys
    assert_raises(ArgumentError) { Scimable::Scope.new(tenant_key: "a") }
    assert_raises(ArgumentError) { Scimable::Scope.new(directory_key: "b") }
  end

  def test_scope_rejects_invalid_keys
    [nil, "", " \t", 123, :tenant, "\xFF".b.force_encoding("UTF-8")].each do |value|
      assert_raises(Scimable::InvalidScope) do
        Scimable::Scope.new(tenant_key: value, directory_key: "directory")
      end
      assert_raises(Scimable::InvalidScope) do
        Scimable::Scope.new(tenant_key: "tenant", directory_key: value)
      end
    end
  end

  def test_scope_is_immutable_and_does_not_freeze_callers_input
    tenant = String.new("tenant")
    directory = String.new("directory")
    scope = Scimable::Scope.new(tenant_key: tenant, directory_key: directory)

    tenant.replace("other")
    directory.replace("other")

    assert_equal "tenant", scope.tenant_key
    assert_equal "directory", scope.directory_key
    assert scope.frozen?
    assert scope.tenant_key.frozen?
    assert scope.directory_key.frozen?
  end

  def test_keys_are_opaque_and_not_normalized
    scope = Scimable::Scope.new(tenant_key: "Tenant", directory_key: "directory ")
    assert_equal "Tenant", scope.tenant_key
    assert_equal "directory ", scope.directory_key
  end
end
