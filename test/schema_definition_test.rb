# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol/built_in_schemas"
require "scimable/protocol/schema_definition"

class SchemaDefinitionTest < Minitest::Test
  Protocol = Scimable::Protocol
  CORE = Protocol::UserWire::USER
  EXT = "urn:example:extension:2.0:User"
  OTHER = "urn:example:other:2.0:User"

  def setup
    @builtins = Protocol::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: true,
      enterprise_attributes: false, groups_path: nil }, groups: nil)
    @extension = Protocol::SchemaDefinition.define(id: EXT, name: "Custom") do |schema|
      schema.attribute("userName", case_exact: true, mutability: "readOnly")
      schema.attribute("costCenter", type: "integer")
      schema.attribute("manager", type: "complex") do |manager|
        manager.attribute("value", required: true, case_exact: true)
        manager.attribute("$ref", type: "reference")
      end
    end
    @other = Protocol::SchemaDefinition.define(id: OTHER, name: "Other") do |schema|
      schema.attribute("costCenter")
    end
    user = @builtins.resource_types.fetch("User").merge(schemaExtensions: [{ schema: EXT, required: false }])
    @registry = Protocol::SchemaRegistry.new(schemas: @builtins.schemas.values + [@extension, @other], resource_types: [user])
  end

  def resolve(path)
    @registry.resolve_attribute(resource_type: "User", path: path)
  end

  def test_core_and_qualified_paths_preserve_canonical_names
    plain = resolve("USERNAME")
    qualified = resolve("#{CORE.upcase}:userName")
    assert_equal plain, qualified
    assert_equal CORE, plain.schema_id
    assert_equal ["userName"], plain.segments
    assert_equal "#{CORE}:userName", plain.qualified_path
    assert_equal "name.givenName", resolve("NAME.GIVENNAME").segments.join(".")
  end

  def test_extension_collision_does_not_override_core
    core = resolve("userName")
    extension = resolve("#{EXT.upcase}:USERNAME")
    assert_equal "readWrite", core.attribute.fetch(:mutability)
    assert_equal "readOnly", extension.attribute.fetch(:mutability)
    assert_equal EXT, extension.schema_id
    assert_equal "integer", resolve("#{EXT}:costcenter").attribute.fetch(:type)
    assert_raises(ArgumentError) { resolve("costCenter") }
  end

  def test_nested_reference_and_parent_descriptor
    result = resolve("#{EXT}:MANAGER.$REF")
    assert_equal ["manager", "$ref"], result.segments
    assert_equal "complex", result.descriptors.first.fetch(:type)
    assert_equal "reference", result.attribute.fetch(:type)
    assert result.frozen?
    assert result.segments.frozen?
    assert result.attribute.frozen?
  end

  def test_rejects_unknown_disabled_and_non_descriptor_paths
    [nil, "", "x" * 2049, "é", "userName.value", "name..givenName", "name.givenName.extra", "emails[type eq \"work\"]", "#{OTHER}:costCenter", "#{EXT}:missing", "#{EXT}:", "#{Protocol::EnterpriseUserAttributes::URN}:department", "externalId"].each do |path|
      assert_raises(ArgumentError, path.inspect) { resolve(path) }
    end
    assert_raises(ArgumentError) { @registry.resolve_attribute(resource_type: "Group", path: "displayName") }
  end

  def test_dsl_returns_detached_immutable_native_descriptor
    name = String.new("level")
    schema = Protocol::SchemaDefinition.define(id: EXT, name: "Custom") { |builder| builder.attribute(name, type: "integer", required: true) }
    name.replace("changed")
    assert_equal "level", schema.fetch(:attributes).first.fetch(:name)
    assert_equal true, schema.fetch(:attributes).first.fetch(:required)
    assert_equal [Protocol::SchemaDefinition::SCHEMA], schema.fetch(:schemas)
    assert_raises(FrozenError) { schema.fetch(:attributes).clear }
  end

  def test_dsl_rejects_invalid_characteristics_and_duplicate_names
    [ { type: "unknown" }, { required: "true" }, { mutability: "unknown" }, { returned: "unknown" }, { uniqueness: "unknown" }, { type: "integer", case_exact: true }, { type: "complex" } ].each do |options|
      assert_raises(ArgumentError) do
        Protocol::SchemaDefinition.define(id: EXT, name: "Custom") { |builder| builder.attribute("value", **options) }
      end
    end
    assert_raises(ArgumentError) do
      Protocol::SchemaDefinition.define(id: EXT, name: "Custom") do |builder|
        builder.attribute("value")
        builder.attribute("VALUE")
      end
    end
    assert_raises(ArgumentError) do
      Protocol::SchemaDefinition.define(id: EXT, name: "Custom") { |builder| builder.attribute("a.b") }
    end
  end
end
