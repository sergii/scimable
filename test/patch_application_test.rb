# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class PatchApplicationTest < Minitest::Test
  P = Scimable::Protocol
  PATCH = P::Patch
  USER = P::UserWire::USER
  GROUP = P::GroupWire::GROUP
  EXT = P::EnterpriseUserAttributes::URN

  def setup
    @registry = P::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: true,
      enterprise_attributes: true, groups_path: nil }, groups: { external_ids: false })
    @engine = PATCH::Application.new(registry: @registry, resource_type: "User")
    @row = { "schemas" => [USER, EXT], "id" => "u1", "userName" => "Ada", "active" => true,
      "name" => { "givenName" => "Ada", "familyName" => "Lovelace" },
      "emails" => [{ "value" => "a@work.invalid", "type" => "work", "primary" => true },
        { "value" => "a@home.invalid", "type" => "home", "primary" => false }],
      EXT => { "department" => "Math" } }
    @original = Marshal.load(Marshal.dump(@row))
  end

  def op(verb, path, value = nil)
    result = { "op" => verb, "path" => path }
    result["value"] = value unless verb == "remove"
    result
  end

  def apply(*operations, snapshot: @row, engine: @engine)
    engine.apply(raw: JSON.generate("schemas" => [PATCH::SCHEMA], "Operations" => operations), snapshot: snapshot)
  end

  def reject(type, *operations)
    error = assert_raises(P::WireError) { apply(*operations) }
    assert_equal type, error.scim_type
    assert_equal @original, @row
  end

  def test_ordered_scalar_and_complex_merges_preserve_unmentioned_children
    result = apply(op("replace", "ACTIVE", false), op("replace", "name", { "GIVENNAME" => "Augusta" }),
      { "op" => "add", "value" => { "title" => "Engineer", "displayName" => "Ada L" } }, op("remove", "title"))
    assert result.changed
    assert_equal false, result.snapshot["active"]
    assert_equal({ "givenName" => "Augusta", "familyName" => "Lovelace" }, result.snapshot["name"])
    refute result.snapshot.key?("title")
    assert_equal "Ada L", result.snapshot["displayName"]
    assert_equal @original, @row
    assert result.snapshot.frozen?
    assert_raises(FrozenError) { result.snapshot["name"]["givenName"].replace("Changed") }
  end

  def test_filtered_leaf_and_primary_normalization
    result = apply(op("replace", 'emails[type eq "home"].value', "new@home.invalid"),
      op("replace", 'emails[type eq "home"].primary', true))
    assert_equal [false, true], result.snapshot["emails"].map { |item| item["primary"] }
    assert_equal "new@home.invalid", result.snapshot["emails"][1]["value"]
    assert_equal @original, @row
    reject("invalidValue", op("replace", 'emails[value pr].primary', true))
  end

  def test_add_remove_and_replace_collection
    existing = @row["emails"].first
    result = apply(op("add", "emails", [existing]))
    refute result.changed
    result = apply(op("add", "emails", [{ "VALUE" => "other@work.invalid", "type" => "work", "primary" => true }]))
    assert_equal [false, false, true], result.snapshot["emails"].map { |item| item["primary"] }
    result = apply(op("remove", 'emails[type eq "work"]'))
    assert_equal [@row["emails"].last], result.snapshot["emails"]
    refute apply(op("remove", 'emails[type eq "missing"]')).changed
    result = apply(op("replace", "emails", [{ "value" => "only@work.invalid" }]))
    assert_equal [{ "value" => "only@work.invalid" }], result.snapshot["emails"]
  end

  def test_atomic_failure_and_identity_invariants
    reject("mutability", op("replace", "active", false), op("remove", "id"))
    reject("mutability", op("remove", "userName"))
    reject("mutability", op("replace", "schemas", [EXT]))
    reject("mutability", op("replace", "meta.version", "new"))
    reject("invalidValue", op("replace", "active", "false"))
    reject("noTarget", op("replace", 'emails[type eq "missing"].value', "x"))
    reject("invalidValue", op("replace", 'emails[type eq "work"]', { "type" => "work" }))
    reject("invalidValue", op("add", 'emails[type eq "work"]', {}))
    reject("noTarget", op("add", 'emails[type eq "missing"]', { "value" => "x" }))
    reject("invalidPath", op("replace", "emails.value", "x"))
    reject("invalidValue", op("replace", "name", { "unknown" => "x" }))
  end

  def test_namespace_and_implicit_schema_activation
    result = apply(op("replace", "#{EXT.upcase}:DEPARTMENT", "Research"))
    assert_equal "Research", result.snapshot.fetch(EXT)["department"]
    assert_equal [USER, EXT], result.snapshot["schemas"]
    without_extension = @row.reject { |key, _| key == EXT }.merge("schemas" => [USER])
    result = apply(op("add", "#{EXT}:department", "Research"), op("replace", "#{EXT}:department", "Development"), snapshot: without_extension)
    assert_equal [USER, EXT], result.snapshot["schemas"]
    assert_equal "Development", result.snapshot.fetch(EXT)["department"]
    refute without_extension.key?(EXT)
    assert_equal [USER], without_extension["schemas"]
  end

  def test_group_member_immutable_leaf_and_element_removal
    engine = PATCH::Application.new(registry: @registry, resource_type: "Group")
    row = { "id" => "g1", "schemas" => [GROUP], "displayName" => "Team", "members" => [{ "value" => "u1" }] }
    result = apply(op("add", "members", [{ "value" => "u2" }]), op("remove", 'members[value eq "u1"]'), snapshot: row, engine: engine)
    assert_equal [{ "value" => "u2" }], result.snapshot["members"]
    error = assert_raises(P::WireError) { apply(op("replace", 'members[value eq "u1"].value', "u2"), snapshot: row, engine: engine) }
    assert_equal "mutability", error.scim_type
    assert_equal [{ "value" => "u1" }], row["members"]
  end

  def test_complex_replacement_cannot_bypass_child_mutability
    ext = P::SchemaDefinition.define(id: "urn:example:extension:2.0:User", name: "Custom") do |schema|
      schema.attribute("details", type: "complex") do |details|
        details.attribute("code", mutability: "immutable")
        details.attribute("note", mutability: "readOnly")
        details.attribute("label")
      end
      schema.attribute("records", type: "complex", multi_valued: true) do |records|
        records.attribute("value")
        records.attribute("note", mutability: "readOnly")
      end
    end
    id = ext.fetch(:id)
    user = @registry.resource_types.fetch("User").merge(schemaExtensions: [{ schema: id, required: false }])
    registry = P::SchemaRegistry.new(schemas: @registry.schemas.values + [ext], resource_types: [user])
    engine = PATCH::Application.new(registry: registry, resource_type: "User")
    row = { "id" => "u1", "userName" => "Ada", "schemas" => [USER, id], id => {
      "details" => { "code" => "original", "note" => "server", "label" => "old" },
      "records" => [{ "value" => "first", "note" => "server" }] } }
    result = apply(op("replace", "#{id}:details", { "label" => "new" }), snapshot: row, engine: engine)
    assert_equal({ "code" => "original", "note" => "server", "label" => "new" }, result.snapshot[id]["details"])
    [op("replace", "#{id}:details", { "code" => "other" }), op("replace", "#{id}:details", { "note" => "other" }),
      op("remove", "#{id}:details"), op("replace", "#{id}:records", [{ "value" => "first" }]),
      op("add", "#{id}:records", [{ "value" => "next", "note" => "client" }])].each do |operation|
      error = assert_raises(P::WireError) { apply(operation, snapshot: row, engine: engine) }
      assert_equal "mutability", error.scim_type
    end
  end

  def test_snapshot_growth_budget_and_pathless_keys
    reject("invalidPath", { "op" => "add", "value" => { "name.givenName" => "Other" } })
    reject("invalidValue", op("replace", 'emails[value pr].value', "a" * 70_000))
  end

  def test_invalid_original_snapshot_and_selection_budget
    assert_raises(TypeError) { apply(op("replace", "active", false), snapshot: @row.merge("active" => "true")) }
    assert_raises(TypeError) { apply(op("replace", "active", false), snapshot: @row.merge("USERNAME" => "Collision")) }
    many = @row.merge("emails" => Array.new(501) { |i| { "value" => "a#{i}", "type" => "work" } })
    error = assert_raises(P::WireError) do
      apply(op("replace", 'emails[type eq "work"].type', "home"), op("replace", 'emails[type eq "home"].type', "work"), snapshot: many)
    end
    assert_equal "invalidValue", error.scim_type
    assert_equal "work", many["emails"].first["type"]
  end
  def test_filtered_record_replacement_and_primary_normalization
    result = apply(op("replace", 'emails[type eq "home"]', { "VALUE" => "new@home.invalid", "TYPE" => "home", "primary" => true }))
    assert_equal [false, true], result.snapshot["emails"].map { |item| item["primary"] }
    assert_equal "new@home.invalid", result.snapshot["emails"][1]["value"]
    result = apply(op("replace", 'emails[type eq "work"]', { "value" => "new@work.invalid" }))
    assert_equal({ "value" => "new@work.invalid" }, result.snapshot["emails"].first)
    result = apply(op("replace", 'emails[value pr]', { "value" => "new@work.invalid" }))
    assert_equal [{ "value" => "new@work.invalid" }, { "value" => "new@work.invalid" }], result.snapshot["emails"]
    reject("invalidValue", op("replace", 'emails[value pr]', { "value" => "x", "primary" => true }))
    reject("noTarget", op("replace", 'emails[type eq "missing"]', { "value" => "x" }))
    reject("invalidValue", op("replace", 'emails[type eq "work"]', nil))
    assert_equal @original, @row
  end

  def test_filtered_record_add_merges_and_preserves_mutability
    result = apply(op("add", 'emails[type eq "home"]', { "VALUE" => "new@home.invalid", "primary" => true }))
    assert_equal({ "value" => "new@home.invalid", "type" => "home", "primary" => true }, result.snapshot["emails"].last)
    assert_equal false, result.snapshot["emails"].first["primary"]
    refute apply(op("add", 'emails[type eq "work"]', { "value" => "a@work.invalid" })).changed
    reject("invalidValue", op("add", 'emails[value pr]', { "primary" => true }))
    reject("invalidValue", op("add", 'emails[type eq "home"]', { "unknown" => "x" }))
    engine = PATCH::Application.new(registry: @registry, resource_type: "Group")
    row = { "id" => "g1", "schemas" => [GROUP], "displayName" => "Team", "members" => [{ "value" => "u1" }] }
    error = assert_raises(P::WireError) do
      apply(op("add", 'members[value eq "u1"]', { "value" => "u2" }), snapshot: row, engine: engine)
    end
    assert_equal "mutability", error.scim_type
    assert_equal [{ "value" => "u1" }], row["members"]
    assert_equal @original, @row
  end

  def test_group_selected_identity_protected_and_duplicate_replacement_normalized
    engine = PATCH::Application.new(registry: @registry, resource_type: "Group")
    row = { "id" => "g1", "schemas" => [GROUP], "displayName" => "Team", "members" => [{ "value" => "u1" }] }
    result = apply(op("replace", 'members[value eq "u1"]', { "value" => "u1" }), snapshot: row, engine: engine)
    refute result.changed
    error = assert_raises(P::WireError) { apply(op("replace", 'members[value eq "u1"]', { "value" => "u2" }), snapshot: row, engine: engine) }
    assert_equal "mutability", error.scim_type
    result = apply(op("replace", "members", [{ "value" => "u2" }, { "VALUE" => "u2" }]), snapshot: row, engine: engine)
    assert_equal [{ "value" => "u2" }], result.snapshot["members"]
    assert_equal [{ "value" => "u1" }], row["members"]
  end

  def test_explicit_schema_transition_and_pathless_extension
    result = apply(op("replace", "schemas", [USER]), op("add", "schemas", [EXT.upcase]),
      { "op" => "add", "value" => { EXT.upcase => { "DEPARTMENT" => "New" } } })
    assert_equal [USER, EXT], result.snapshot["schemas"]
    assert_equal({ "department" => "New" }, result.snapshot.fetch(EXT))
    result = apply(op("replace", "schemas", [USER]))
    refute result.snapshot.key?(EXT)
    assert_equal [USER], result.snapshot["schemas"]
    reject("invalidValue", op("add", "schemas", ["urn:unknown:extension"]))
    reject("invalidValue", op("add", "schemas", [EXT, EXT.upcase]))
    reject("invalidValue", { "op" => "add", "value" => { "schemas" => [EXT], "title" => "Ambiguous" } })
  end

  def test_required_extension_fields_and_atomic_activation
    id = "urn:example:required:2.0:User"
    ext = P::SchemaDefinition.define(id: id, name: "Custom") do |schema|
      schema.attribute("code", required: true)
      schema.attribute("label")
      schema.attribute("serverCode", mutability: "immutable")
    end
    user = @registry.resource_types.fetch("User").merge(schemaExtensions: [{ schema: id, required: false }])
    registry = P::SchemaRegistry.new(schemas: @registry.schemas.values + [ext], resource_types: [user])
    engine = PATCH::Application.new(registry: registry, resource_type: "User")
    row = { "schemas" => [USER], "id" => "u1", "userName" => "Ada" }
    error = assert_raises(P::WireError) { apply(op("add", "#{id}:label", "Missing code"), snapshot: row, engine: engine) }
    assert_equal "invalidValue", error.scim_type
    result = apply({ "op" => "add", "value" => { id => { "label" => "New", "code" => "x", "serverCode" => "fixed" } } }, snapshot: row, engine: engine)
    assert_equal [USER, id], result.snapshot["schemas"]
    assert_equal "x", result.snapshot[id]["code"]
    assert_equal [USER], row["schemas"]
    error = assert_raises(P::WireError) { apply(op("replace", "schemas", [USER]), snapshot: result.snapshot, engine: engine) }
    assert_equal "mutability", error.scim_type
    assert_equal "fixed", result.snapshot[id]["serverCode"]
    error = assert_raises(P::WireError) do
      apply(op("add", "#{id}:code", "x"), op("remove", "id"), snapshot: row, engine: engine)
    end
    assert_equal "mutability", error.scim_type
    assert_equal [USER], row["schemas"]
  end

  def test_okta_echoed_group_id_is_a_route_assertion_not_a_mutation
    engine = PATCH::Application.new(registry: @registry, resource_type: "Group")
    row = { "id" => "g1", "schemas" => [GROUP], "displayName" => "Team", "members" => [{ "value" => "u1" }] }
    echo = { "op" => "replace", "value" => { "id" => "g1", "displayName" => "Team" } }
    raw = ->(*ops) { JSON.generate("schemas" => [PATCH::SCHEMA], "Operations" => ops) }
    error = assert_raises(P::WireError) { engine.prepare(raw: raw.call(echo)).apply(snapshot: row) }
    assert_equal "mutability", error.scim_type
    prepared = engine.prepare(raw: raw.call(echo), echoed_group_id: "g1")
    refute prepared.apply(snapshot: row).changed
    assert_equal row, prepared.apply(snapshot: row).snapshot
    refute prepared.changeset.operations.first.value.key?("id")
    renamed = echo.merge("value" => { "ID" => "g1", "displayName" => "Renamed" })
    assert_equal row.merge("displayName" => "Renamed"), engine.prepare(raw: raw.call(renamed), echoed_group_id: "g1").apply(snapshot: row).snapshot
    [echo.merge("value" => { "id" => "other", "displayName" => "Wrong" }),
      echo.merge("value" => { "id" => nil, "displayName" => "Wrong" }),
      echo.merge("value" => { "id" => "g1" }),
      echo.merge("op" => "add"),
      echo.merge("value" => echo.fetch("value").merge("meta" => {})),
      op("replace", "id", "g1")].each do |operation|
      error = assert_raises(P::WireError) { engine.prepare(raw: raw.call(operation), echoed_group_id: "g1").apply(snapshot: row) }
      assert_equal "mutability", error.scim_type
    end
    duplicate = echo.merge("value" => echo.fetch("value").merge("ID" => "g1"))
    error = assert_raises(P::WireError) { engine.prepare(raw: raw.call(duplicate), echoed_group_id: "g1") }
    assert_equal "invalidValue", error.scim_type
    assert_equal "Team", row.fetch("displayName")
    user_echo = { "op" => "replace", "value" => { "id" => "u1", "displayName" => "Other" } }
    error = assert_raises(P::WireError) { @engine.prepare(raw: raw.call(user_echo), echoed_group_id: "u1").apply(snapshot: @row) }
    assert_equal "mutability", error.scim_type
  end
  def test_okta_group_member_display_is_non_authoritative
    engine = PATCH::Application.new(registry: @registry, resource_type: "Group")
    row = { "id" => "g1", "schemas" => [GROUP], "displayName" => "Team", "members" => [] }
    operation = op("add", "members", [{ "value" => "u1", "display" => "Ignored label" }])
    raw = ->(*ops) { JSON.generate("schemas" => [PATCH::SCHEMA], "Operations" => ops) }
    error = assert_raises(P::WireError) { engine.prepare(raw: raw.call(operation)).apply(snapshot: row) }
    assert_equal "invalidValue", error.scim_type
    prepared = engine.prepare(raw: raw.call(operation), echoed_group_id: "g1")
    result = prepared.apply(snapshot: row)
    assert_equal [{ "value" => "u1" }], result.snapshot.fetch("members")
    refute_includes JSON.generate(prepared.changeset.operations.first.value), "Ignored label"
    refute prepared.apply(snapshot: result.snapshot).changed
    [
      op("add", "members", [{ "value" => "u1", "display" => 123 }]),
      op("add", "members", [{ "value" => "u1", "display" => "x" * 1025 }]),
      op("add", "members", [{ "value" => "u1", "display" => "x\n" }]),
      op("add", "members", [{ "value" => "u1", "display" => "x", "unknown" => true }]),
      op("add", "members", [{ "value" => "u1", "display" => "x", "DISPLAY" => "y" }]),
      op("replace", "members", [{ "value" => "u1", "display" => "x" }])
    ].each do |invalid|
      assert_raises(P::WireError) { engine.prepare(raw: raw.call(invalid), echoed_group_id: "g1").apply(snapshot: row) }
    end
    assert_empty row.fetch("members")
  end
end
