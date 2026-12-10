# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class UserWireTest < Minitest::Test
  Wire = Scimable::Protocol::UserWire

  def test_patch_is_detached_and_ordered
    original = { "id" => "u", "userName" => "old", "active" => true,
      "name" => { "givenName" => "Ada", "familyName" => "Example" },
      "emails" => [{ "value" => "old", "primary" => true }] }
    payload = Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => [
      { "op" => "replace", "path" => "name.givenName", "value" => "Grace" },
      { "op" => "add", "path" => "emails", "value" => [{ "value" => "new", "primary" => true }] },
      { "op" => "replace", "path" => "active", "value" => false }
    ] }, profile_attributes: true)
    result = Wire.apply_patch(original, payload)
    assert_equal "Grace", result.dig("name", "givenName")
    assert_equal "Example", result.dig("name", "familyName")
    assert_equal [false, true], result.fetch("emails").map { |item| item.fetch("primary") }
    assert_equal false, result.fetch("active")
    assert_equal "Ada", original.dig("name", "givenName")
    assert_equal true, original.fetch("emails").first.fetch("primary")
    assert_equal true, original.fetch("active")
  end

  def test_replacement_rejects_ambiguous_attributes
    assert_raises(Scimable::Protocol::WireError) do
      Wire.replacement({ "schemas" => [Wire::USER], "userName" => "one", "USERNAME" => "two" })
    end
    assert_raises(Scimable::Protocol::WireError) do
      Wire.replacement({ "schemas" => [Wire::USER], "userName" => "one", "active" => "false" })
    end
  end

  def test_unsupported_fields_and_paths_are_rejected
    ["active", "userName", "id", "emails[type eq \"work\"].value"].each do |path|
      assert_raises(Scimable::Protocol::WireError) do
        Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => [{ "op" => "remove", "path" => path }] }, profile_attributes: true)
      end
    end
  end
  def test_enterprise_opt_in_and_reference_normalization
    urn = Scimable::Protocol::EnterpriseUserAttributes::URN
    body = { "schemas" => [Wire::USER, urn], "userName" => "employee", urn => { "manager" => { "value" => "boss", "$ref" => "/custom/Users/boss" } } }
    assert_raises(Scimable::Protocol::WireError) { Wire.replacement(body) }
    result = Wire.replacement(body, enterprise_attributes: true, reference_root: "/custom/Users")
    assert_equal({ "value" => "boss" }, result.dig(urn, "manager"))
    assert_raises(Scimable::Protocol::WireError) { Wire.replacement(body, enterprise_attributes: true, reference_root: "/other/Users") }
    assert_raises(Scimable::Protocol::WireError) do
      Wire.replacement(body.merge(urn => { "manager" => { "value" => "../boss" } }), enterprise_attributes: true)
    end
  end

  def test_enterprise_patch_does_not_mutate_original_and_removes_nulls
    urn = Scimable::Protocol::EnterpriseUserAttributes::URN
    original = { "id" => "employee", urn => { "department" => "Old", "manager" => { "value" => "old" } } }
    body = { "schemas" => [Wire::PATCH], "Operations" => [{ "op" => "replace", "path" => urn, "value" => { "department" => nil, "manager" => { "value" => "boss", "$ref" => "/custom/Users/boss" } } }] }
    assert_raises(Scimable::Protocol::WireError) { Wire.patch(body) }
    payload = Wire.patch(body, enterprise_attributes: true, reference_root: "/custom/Users")
    assert_equal({ "value" => "boss" }, payload.fetch(:operations).first.dig("value", "manager"))
    changed = Wire.apply_patch(original, payload)
    assert_equal({ "manager" => { "value" => "boss" } }, changed.fetch(urn))
    assert_equal "Old", original.dig(urn, "department")
    assert_equal "old", original.dig(urn, "manager", "value")
  end

  def test_active_patch_normalizes_only_boolean_strings
    ["True", "FALSE", true, false].each do |value|
      expected = value == true || value == "True"
      [ { "op" => "Replace", "path" => "ACTIVE", "value" => value },
        { "op" => "replace", "value" => { "active" => value } } ].each do |op|
        payload = Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => [op] })
        assert_equal expected, payload.fetch(:operations).first.fetch("value")
        assert_equal expected, Wire.apply_patch({ "active" => !expected }, payload).fetch("active")
      end
    end
    [" false ", "1", 1, nil, [], "yes"].each do |value|
      assert_raises(Scimable::Protocol::WireError) do
        Wire.patch({ "schemas" => [Wire::PATCH], "Operations" => [{ "op" => "replace", "path" => "active", "value" => value }] })
      end
    end
  end

  def test_filtered_email_replacement_is_bounded_and_detached
    original = { "emails" => [{ "type" => "WORK", "value" => "old", "primary" => true }, { "type" => "home", "value" => "other" }] }
    op = { "op" => "Replace", "path" => 'emails[type eq "work"].value', "value" => "new" }
    body = { "schemas" => [Wire::PATCH], "Operations" => [op] }
    assert_raises(Scimable::Protocol::WireError) { Wire.patch(body) }
    payload = Wire.patch(body, profile_attributes: true)
    result = Wire.apply_patch(original, payload)
    assert_equal [{ "type" => "WORK", "value" => "new", "primary" => true }, { "type" => "home", "value" => "other" }], result.fetch("emails")
    assert_equal "old", original.fetch("emails").first.fetch("value")
    error = assert_raises(Scimable::Protocol::WireError) { Wire.apply_patch({}, payload) }
    assert_equal "noTarget", error.scim_type
    ['emails[type co "work"].value', 'emails[type eq "work"].primary', 'phoneNumbers[type eq "work"].value', 'emails[type eq "work" or type eq "home"].value'].each do |path|
      assert_raises(Scimable::Protocol::WireError) { Wire.patch(body.merge("Operations" => [op.merge("path" => path)]), profile_attributes: true) }
    end
    [nil, 123, "", " ", "\n"].each do |value|
      assert_raises(Scimable::Protocol::WireError) { Wire.patch(body.merge("Operations" => [op.merge("value" => value)]), profile_attributes: true) }
    end
    assert_raises(Scimable::Protocol::WireError) { Wire.patch(body.merge("Operations" => [op.merge("op" => "add")]), profile_attributes: true) }
  end

  def test_enterprise_patch_accepts_only_matching_extension_schema_marker
    urn = Scimable::Protocol::EnterpriseUserAttributes::URN
    %w[add replace].each do |verb|
      value = { "schemas" => [urn], "department" => "Engineering", "manager" => { "value" => "boss", "$ref" => "/custom/Users/boss" } }
      op = { "op" => verb, "path" => urn, "value" => value }
      body = { "schemas" => [Wire::PATCH], "Operations" => [op] }
      payload = Wire.patch(body, enterprise_attributes: true, reference_root: "/custom/Users")
      assert_equal({ "department" => "Engineering", "manager" => { "value" => "boss" } }, payload.fetch(:operations).first.fetch("value"))
      assert_equal [urn], value.fetch("schemas")
      [[], [Wire::USER], [urn, urn], nil].each do |marker|
        assert_raises(Scimable::Protocol::WireError) do
          Wire.patch(body.merge("Operations" => [op.merge("value" => value.merge("schemas" => marker))]), enterprise_attributes: true, reference_root: "/custom/Users")
        end
      end
    end
  end

  def test_replacement_preserves_unasserted_active_without_retaining_other_fields
    snapshot = { "id" => "u", "userName" => "old", "active" => false, "displayName" => "Old" }
    body = { "schemas" => [Wire::USER], "userName" => "new" }
    payload = Wire.replacement(body, expected_id: "u")
    refute payload.key?("active")
    assert_equal({ "id" => "u", "userName" => "new", "active" => false }, Wire.apply_replacement(snapshot, payload))
    assert_equal true, Wire.replacement(body).fetch("active")
    assert_equal false, snapshot.fetch("active")
    assert_equal true, Wire.apply_replacement(snapshot, Wire.replacement(body.merge("active" => true), expected_id: "u")).fetch("active")
    assert_raises(Scimable::Protocol::WireError) { Wire.apply_replacement(snapshot, payload.merge("active" => nil)) }
  end

  def test_opt_in_unassigned_active_is_never_defaulted_to_true
    original = { "id" => "u", "userName" => "old", "active" => false }
    body = { "schemas" => [Wire::USER], "userName" => "new" }
    options = { allow_unassigned_active: true }
    refute Wire.replacement(body, **options).key?("active")
    refute Wire.replacement(body.merge("active" => nil), **options).key?("active")
    clear = Wire.replacement(body.merge("active" => nil), expected_id: "u", **options)
    assert clear.key?("active")
    assert_nil clear.fetch("active")
    refute Wire.apply_replacement(original, clear, **options).key?("active")
    unchanged = Wire.replacement(body, expected_id: "u", **options)
    assert_equal false, Wire.apply_replacement(original, unchanged, **options).fetch("active")
    refute Wire.apply_replacement(original.except("active"), unchanged, **options).key?("active")
    [{ "op" => "remove", "path" => "active" }, { "op" => "replace", "path" => "active", "value" => nil }].each do |op|
      patch = { "schemas" => [Wire::PATCH], "Operations" => [op] }
      assert_raises(Scimable::Protocol::WireError) { Wire.patch(patch) }
      normalized = Wire.patch(patch, **options)
      assert_raises(Scimable::Protocol::WireError) { Wire.apply_patch(original, normalized) }
      refute Wire.apply_patch(original, normalized, **options).key?("active")
      assert_equal false, original.fetch("active")
    end
  end

end
