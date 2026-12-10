# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class ValueValidatorTest < Minitest::Test
  Protocol = Scimable::Protocol
  Validator = Protocol::ValueValidator

  def setup
    @registry = Protocol::BuiltInSchemas.registry(users: { external_ids: true, profile_attributes: true,
      enterprise_attributes: true, groups_path: nil }, groups: { external_ids: false })
  end

  def resolve(path, resource = "User")
    @registry.resolve_attribute(resource_type: resource, path: path)
  end

  def descriptor(type, **options)
    { name: "value", type: type }.merge(options)
  end

  def invalid(type, value, **options)
    error = assert_raises(Protocol::WireError) { Validator.validate!(descriptor: descriptor(type, **options), value: value) }
    assert_equal "invalidValue", error.scim_type
  end

  def test_common_attributes_are_implicit_and_external_id_is_configured
    assert_equal "readOnly", resolve("ID").attribute.fetch(:mutability)
    assert_equal "always", resolve("id").attribute.fetch(:returned)
    assert_equal true, resolve("externalID").attribute.fetch(:caseExact)
    assert_equal true, resolve("schemas").attribute.fetch(:multiValued)
    assert_equal "dateTime", resolve("META.CREATED").attribute.fetch(:type)
    assert_equal "reference", resolve("meta.location").attribute.fetch(:type)
    assert_equal "readOnly", resolve("meta.version").attribute.fetch(:mutability)
    assert_raises(ArgumentError) { resolve("externalId", "Group") }
    assert_raises(ArgumentError) { resolve("#{Protocol::EnterpriseUserAttributes::URN}:id") }
    assert_equal resolve("id"), resolve("#{Protocol::UserWire::USER}:ID")
    refute_includes @registry.schemas.fetch(Protocol::UserWire::USER).fetch(:attributes).map { |a| a.fetch(:name) }, "id"
  end

  def test_core_cannot_redefine_common_attributes
    core = @registry.schemas.fetch(Protocol::UserWire::USER)
    resource = @registry.resource_types.fetch("User")
    assert_raises(ArgumentError) do
      Protocol::SchemaRegistry.new(schemas: @registry.schemas.values.map { |s| s == core ? s.merge(attributes: s.fetch(:attributes) + [descriptor("string", name: "ID")]) : s }, resource_types: [resource])
    end
  end

  def test_scalar_types_without_coercion
    { "string" => "é", "boolean" => false, "integer" => 5, "decimal" => 1.25,
      "dateTime" => "2026-12-10T01:02:03.123+02:00", "reference" => "Users/123", "binary" => "Zg==" }.each do |type, value|
      assert_same value, Validator.validate!(descriptor: descriptor(type), value: value)
    end
    invalid("string", "\xFF".b.force_encoding("UTF-8"))
    invalid("string", "x" * (Validator::MAX_STRING_BYTES + 1))
    invalid("boolean", "false")
    invalid("integer", 1.0)
    invalid("integer", "1")
    invalid("decimal", Float::INFINITY)
    invalid("decimal", 1)
    invalid("dateTime", "2026-02-30T01:02:03Z")
    invalid("dateTime", "2026-12-10")
    invalid("dateTime", "2026-12-10T01:02:03+14:01")
    invalid("reference", "bad uri")
    invalid("reference", "Users/%xy")
    invalid("binary", "Z!==")
    invalid("binary", "Zh==")
    assert_equal "Zg", Validator.validate!(descriptor: descriptor("binary"), value: "Zg")
    assert_equal "2026-12-10T01:02:03", Validator.validate!(descriptor: descriptor("dateTime"), value: "2026-12-10T01:02:03")
  end

  def test_cardinality_and_unassigned_values
    assert_nil Validator.validate!(descriptor: descriptor("boolean"), value: nil)
    assert_equal [], Validator.validate!(descriptor: descriptor("string", multiValued: true), value: [])
    assert_equal [false], Validator.validate!(descriptor: descriptor("boolean", multiValued: true, required: true), value: [false])
    invalid("string", [], required: true, multiValued: true)
    invalid("boolean", nil, required: true)
    invalid("string", ["x"])
    invalid("string", "x", multiValued: true)
    invalid("string", [nil], multiValued: true)
    invalid("string", ["x"] * (Validator::MAX_ITEMS + 1), multiValued: true)
  end

  def test_complex_values_reject_unknown_duplicate_and_missing_required_children
    emails = resolve("emails").attribute
    valid = [{ "VALUE" => "a@example.invalid", "primary" => true }, { "value" => "b@example.invalid" }]
    assert_same valid, Validator.validate!(descriptor: emails, value: valid)
    [[{ "primary" => true }], [{ "value" => "x", "VALUE" => "y" }], [{ "value" => "x", "secret" => true }],
      [{ "value" => "x", "primary" => true }, { "value" => "y", "PRIMARY" => true }], [nil], [{ "value" => nil }]].each do |value|
      error = assert_raises(Protocol::WireError) { Validator.validate!(descriptor: emails, value: value) }
      assert_equal "invalidValue", error.scim_type
    end
  end

  def test_leaf_write_guard_preserves_read_only_and_requires_operation_aware_changes
    assert_equal false, Validator.validate_leaf_assignment!(resolution: resolve("active"), current: true, proposed: false)
    assert_equal "Alice", Validator.validate_leaf_assignment!(resolution: resolve("name.givenName"), current: nil, proposed: "Alice")
    %w[id meta.location].each do |path|
      error = assert_raises(Protocol::WireError) { Validator.validate_leaf_assignment!(resolution: resolve(path), current: nil, proposed: "new") }
      assert_equal "mutability", error.scim_type
    end
    %w[emails emails.value schemas].each do |path|
      error = assert_raises(Protocol::WireError) { Validator.validate_leaf_assignment!(resolution: resolve(path), current: nil, proposed: "new") }
      assert_equal "invalidPath", error.scim_type
    end
  end

  def test_immutable_scalar_may_be_assigned_once_or_preserve_value
    extension = Protocol::SchemaDefinition.define(id: "urn:example:extension:2.0:User", name: "Custom") do |schema|
      schema.attribute("code", mutability: "immutable")
    end
    resource = @registry.resource_types.fetch("User")
    resource = resource.merge(schemaExtensions: resource.fetch(:schemaExtensions) + [{ schema: extension.fetch(:id), required: false }])
    registry = Protocol::SchemaRegistry.new(schemas: @registry.schemas.values + [extension], resource_types: [resource])
    resolution = registry.resolve_attribute(resource_type: "User", path: "#{extension.fetch(:id)}:code")
    assert_equal "x", Validator.validate_leaf_assignment!(resolution: resolution, current: nil, proposed: "x")
    assert_equal "x", Validator.validate_leaf_assignment!(resolution: resolution, current: "x", proposed: "x")
    ["y", nil].each do |value|
      error = assert_raises(Protocol::WireError) { Validator.validate_leaf_assignment!(resolution: resolution, current: "x", proposed: value) }
      assert_equal "mutability", error.scim_type
    end
  end
end
