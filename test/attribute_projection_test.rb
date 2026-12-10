# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class AttributeProjectionTest < Minitest::Test
  Projection = Scimable::Protocol::AttributeProjection
  USER = Scimable::Protocol::UserWire::USER
  EXT = Scimable::Protocol::EnterpriseUserAttributes::URN

  def document
    { "schemas" => [USER, EXT], "id" => "u", "userName" => "ada", "active" => false,
      "name" => { "givenName" => "Ada", "familyName" => "Example" },
      "emails" => [{ "value" => "work@example.invalid", "type" => "work", "primary" => true }, { "value" => "home@example.invalid", "type" => "home" }],
      EXT => { "department" => "R&D", "manager" => { "value" => "m", "$ref" => "/Users/m" } },
      "meta" => { "location" => "/Users/u", "resourceType" => "User" } }
  end

  def project(query, doc = document, extensions: [EXT])
    Projection.new(query, core_schema: USER, extensions: extensions).call(doc)
  end

  def test_include_preserves_always_and_selects_nested_paths_case_insensitively
    original = document
    result = project({ "attributes" => " NAME.givenNAME, emails.value, #{EXT.upcase}:manager.$ref, ACTIVE " }, original)
    assert_equal({ "schemas" => [USER, EXT], "id" => "u", "active" => false,
      "name" => { "givenName" => "Ada" }, "emails" => [{ "value" => "work@example.invalid" }, { "value" => "home@example.invalid" }],
      EXT => { "manager" => { "$ref" => "/Users/m" } } }, result)
    assert_equal document, original
  end

  def test_exclude_preserves_always_and_other_subattributes
    result = project({ "excludedAttributes" => "schemas,ID,emails.type,#{EXT}:manager.value,meta.location,name" })
    assert_equal "u", result.fetch("id")
    assert_equal [USER, EXT], result.fetch("schemas")
    refute result.key?("name")
    assert_equal [{ "value" => "work@example.invalid", "primary" => true }, { "value" => "home@example.invalid" }], result.fetch("emails")
    assert_equal({ "department" => "R&D", "manager" => { "$ref" => "/Users/m" } }, result.fetch(EXT))
    assert_equal({ "resourceType" => "User" }, result.fetch("meta"))
  end

  def test_whole_attribute_wins_over_nested_selection
    assert_equal document.fetch("emails"), project({ "attributes" => "emails.value,emails" }).fetch("emails")
    refute project({ "excludedAttributes" => "emails.value,emails" }).key?("emails")
    assert_equal document.fetch(EXT), project({ "attributes" => EXT }).fetch(EXT)
    refute project({ "excludedAttributes" => EXT }).key?(EXT)
  end

  def test_core_schema_qualified_and_unknown_paths
    assert_equal({ "schemas" => [USER, EXT], "id" => "u", "userName" => "ada" }, project({ "attributes" => "#{USER}:USERNAME,unknown,urn:example:User:userName" }))
    assert_equal %w[schemas id], project({ "attributes" => "unknown,active.value,#{EXT}:manager.unknown" }).keys
    assert_equal document, project({ "excludedAttributes" => "unknown,urn:example:User:userName" })
    assert_equal %w[schemas id], project({ "attributes" => "#{EXT}:department" }, document, extensions: []).keys
  end

  def test_symbol_keyed_group_documents_and_empty_projection
    doc = { schemas: [Scimable::Protocol::GroupWire::GROUP], id: "g", displayName: "Team", members: [{ value: "u" }] }
    assert_equal({ schemas: doc[:schemas], id: "g", members: [{ value: "u" }] }, Projection.new({ "attributes" => "members.value" }, core_schema: doc[:schemas].first).call(doc))
    refute Projection.new({ "excludedAttributes" => "members.value" }, core_schema: doc[:schemas].first).call(doc).key?(:members)
  end

  def test_invalid_projection_is_rejected
    [ { "attributes" => "name", "excludedAttributes" => "emails" }, { "attributes" => "" },
      { "attributes" => "name,,emails" }, { "attributes" => "emails[type eq \"work\"]" },
      { "attributes" => "name..givenName" }, { "attributes" => ["name"] }, { "attributes" => (['id'] * 101).join(',') },
      { "attributes" => "x" * 2049 } ].each do |query|
      assert_equal "invalidValue", assert_raises(Scimable::Protocol::WireError) { project(query) }.scim_type
    end
  end
end
