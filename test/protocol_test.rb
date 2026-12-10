# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class ProtocolTest < Minitest::Test
  Group = Scimable::Protocol::GroupWire
  Profile = Scimable::Protocol::UserProfileAttributes
  Enterprise = Scimable::Protocol::EnterpriseUserAttributes
  WireError = Scimable::Protocol::WireError

  def test_json_decode_and_bounded_errors
    assert_equal({ "x" => 1 }, Group.decode('{"x":1}'))
    [nil, '{', '{"x":1,"x":2}', ' ' * (Group::MAX_BODY + 1)].each do |raw|
      error = assert_raises(WireError) { Group.decode(raw) }
      assert_equal "invalidSyntax", error.scim_type
      refute_includes error.message, raw if raw.is_a?(String) && raw.bytesize > 10
    end
  end

  def test_json_decoder_validates_utf8_bytes_from_rack
    valid = '{"displayName":"Київ"}'.b
    assert_equal({ "displayName" => "Київ" }, Group.decode(valid))
    assert_equal Encoding::BINARY, valid.encoding
    malformed = "{\"displayName\":\"\xff\"}".b
    error = assert_raises(WireError) { Group.decode(malformed) }
    assert_equal "invalidSyntax", error.scim_type
    assert_equal Encoding::BINARY, malformed.encoding
  end

  def test_group_wire_normalizes_without_modifying_input
    body = { "schemas" => [Group::GROUP], "id" => "g", "displayName" => "Engineering",
      "members" => [{ "value" => "u", "$ref" => nil, "display" => "Untrusted label" }], "externalId" => "ext" }
    original = Marshal.load(Marshal.dump(body))
    assert_equal({ display_name: "Engineering", member_ids: ["u"], external_id: "ext" },
      Group.replacement(body, external_ids: true, expected_id: "g"))
    assert_equal original, body
    error = assert_raises(WireError) { Group.replacement(body, external_ids: true, expected_id: "other") }
    assert_equal "mutability", error.scim_type
  end

  def test_group_patch_and_projection
    body = { "schemas" => [Group::PATCH], "Operations" => [
      { "op" => "Add", "path" => "members", "value" => [{ "value" => "a" }] },
      { "op" => "Remove", "path" => 'members[value eq "b"]' }] }
    assert_equal({ operations: [{ add: ["a"] }, { remove: ["b"] }] }, Group.patch(body))
    row = { id: "g", display_name: "Team", member_ids: ["a"], external_id: "E" }
    resource = Group.resource(row, collection_path: "/identity/Groups", exclude_members: true)
    assert_equal "/identity/Groups/g", resource.dig(:meta, :location)
    assert_equal "E", resource[:externalId]
    refute resource.key?(:members)
    assert_equal [{ value: "a" }], Group.resource(row)[:members]
  end

  def test_group_query_is_bounded_and_case_exact_external_id_is_preserved
    assert_equal [1, 100, ["externalid", "AbC"], true], Group.list_query({
      "startIndex" => "0", "count" => "200", "filter" => 'externalId eq "AbC"', "excludedAttributes" => "members"
    }, external_ids: true)
    error = assert_raises(WireError) { Group.list_query({ "filter" => 'externalId eq "AbC"' }) }
    assert_equal "invalidFilter", error.scim_type
    assert_raises(WireError) { Group.show_projection({ "id" => "forged" }) }
  end

  def test_profile_normalization_is_independent_of_host_models
    source = { "NAME" => { "givenName" => "Ada" }, "emails" => [{ "value" => "a@example.invalid", "display" => "Ignored" }], "userName" => "untouched" }
    expected = { "name" => { "givenName" => "Ada" }, "emails" => [{ "value" => "a@example.invalid" }] }
    assert_equal expected, Profile.extract(source)
    assert_equal "Ignored", source.dig("emails", 0, "display")
    assert_raises(WireError) { Profile.extract({ "name" => {}, "NAME" => {} }) }
    assert_raises(WireError) { Profile.normalize("emails", [{ "value" => "x", "primary" => "true" }]) }
  end

  def test_profile_patch_operates_on_caller_owned_snapshot
    row = { "name" => { "givenName" => "Ada", "familyName" => "Example" } }
    assert Profile.apply(row, "name.givenName", "replace", { "value" => "Grace" })
    assert_equal({ "givenName" => "Grace", "familyName" => "Example" }, row["name"])
    refute Profile.apply(row, "id", "replace", { "value" => "forged" })
    assert_raises(WireError) { Profile.apply(row, "name.unknown", "replace", { "value" => "x" }) }
  end

  def test_enterprise_normalization_does_not_resolve_identity_or_fetch_urls
    urn = Enterprise::URN
    data = { "schemas" => [Enterprise::USER_SCHEMA, urn], urn => { "department" => "Engineering", "manager" => { "value" => "u" } } }
    assert_equal({ "department" => "Engineering", "manager" => { "value" => "u", "$ref" => "/scim/v2/Users/u" } }, Enterprise.extract(data, require_schema: true))
    assert_raises(WireError) { Enterprise.manager({ "value" => "u", "$ref" => "https://example.invalid/users/u" }) }
    assert_raises(WireError) { Enterprise.extract(data.except("schemas"), require_schema: true) }
    row = { urn => Enterprise.extract(data) }
    Enterprise.sync_schema(row)
    assert_equal [Enterprise::USER_SCHEMA, urn], row["schemas"]
    assert Enterprise.apply(row, urn, "remove", {})
    Enterprise.sync_schema(row)
    assert_equal [Enterprise::USER_SCHEMA], row["schemas"]
  end
end
