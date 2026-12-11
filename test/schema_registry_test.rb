# frozen_string_literal: true

require "minitest/autorun"
require "scimable"
require "scimable/protocol/built_in_schemas"

class SchemaRegistryTest < Minitest::Test
  Registry = Scimable::Protocol::SchemaRegistry
  BuiltIns = Scimable::Protocol::BuiltInSchemas
  CORE = "urn:ietf:params:scim:schemas:core:2.0"
  USER = "#{CORE}:User"
  GROUP = "#{CORE}:Group"
  ENTERPRISE = Scimable::Protocol::EnterpriseUserAttributes::URN

  def user_options(**options)
    { external_ids: false, profile_attributes: false, enterprise_attributes: false, groups_path: nil }.merge(options)
  end

  def registry(users: user_options, groups: { external_ids: false })
    BuiltIns.registry(users: users, groups: groups)
  end

  def schema(id = USER, attributes: [{ name: "userName", type: "string" }])
    { schemas: ["#{CORE}:Schema"], id: id, name: "User", attributes: attributes }
  end

  def resource(id = "User", urn: USER, extensions: [])
    { schemas: ["#{CORE}:ResourceType"], id: id, name: id, schema: urn, schemaExtensions: extensions, endpoint: "/Users" }
  end

  def test_builtin_minimal_resources_and_discovery_paths
    instance = registry
    assert_equal [USER, GROUP], instance.schemas.keys
    assert_equal %w[User Group], instance.resource_types.keys
    assert_equal %w[userName active], instance.schemas.fetch(USER).fetch(:attributes).map { |attribute| attribute.fetch(:name) }
    ["", "/scim/v2", "/internal/scim"].each do |root|
      assert_equal "#{root}/Schemas/#{USER}", instance.schema_documents(root: root).fetch(USER).dig(:meta, :location)
      assert_equal "#{root}/ResourceTypes/User", instance.resource_type_documents(root: root).fetch("User").dig(:meta, :location)
    end
    refute instance.schemas.fetch(USER).key?(:meta)
  end

  def test_optional_attributes_and_extension_are_explicit
    instance = registry(users: user_options(external_ids: true, profile_attributes: true, enterprise_attributes: true, groups_path: "/scim/v2/Groups"))
    assert_equal [USER, ENTERPRISE, GROUP], instance.schemas.keys
    user = instance.schemas.fetch(USER)
    assert_includes user.fetch(:description), "externalId attribute enabled"
    names = user.fetch(:attributes).map { |attribute| attribute.fetch(:name) }
    assert_equal %w[userName active groups displayName title locale name emails phoneNumbers], names
    assert_equal "readOnly", user.fetch(:attributes).find { |a| a[:name] == "groups" }.fetch(:mutability)
    assert_equal [{ schema: ENTERPRISE, required: false }], instance.resource_types.fetch("User").fetch(:schemaExtensions)
    assert_equal "EnterpriseUser", instance.schemas.fetch(ENTERPRISE).fetch(:name)
  end

  def test_disabled_resources_are_not_registered
    assert_equal [GROUP], registry(users: nil).schemas.keys
    assert_equal ["Group"], registry(users: nil).resource_types.keys
    assert_equal [USER], registry(groups: nil).schemas.keys
    assert_equal ["User"], registry(groups: nil).resource_types.keys
  end

  def test_registry_deeply_detaches_and_freezes_metadata
    input = schema(attributes: [{ name: String.new("emails"), type: "complex", subAttributes: [{ name: String.new("value"), type: "string" }] }])
    instance = Registry.new(schemas: [input], resource_types: [resource])
    input[:attributes].first[:subAttributes].first[:name].replace("changed")
    descriptor = instance.schemas.fetch(USER)
    assert_equal "value", descriptor[:attributes].first[:subAttributes].first[:name]
    assert_raises(FrozenError) { descriptor[:attributes].first[:subAttributes].first[:name].replace("mutated") }
    assert_raises(FrozenError) { instance.schemas.clear }
    assert instance.frozen?
    response = instance.schema_documents(root: "/one").fetch(USER)
    response[:meta][:location] = "/changed"
    assert_equal "/two/Schemas/#{USER}", instance.schema_documents(root: "/two").fetch(USER).dig(:meta, :location)
  end

  def test_rejects_duplicate_schema_and_resource_identifiers
    assert_raises(ArgumentError) { Registry.new(schemas: [schema, schema(USER.upcase)], resource_types: []) }
    assert_raises(ArgumentError) { Registry.new(schemas: [schema], resource_types: [resource, resource("user")]) }
  end

  def test_rejects_unknown_and_duplicate_schema_references
    assert_raises(ArgumentError) { Registry.new(schemas: [schema], resource_types: [resource(urn: GROUP)]) }
    assert_raises(ArgumentError) { Registry.new(schemas: [schema], resource_types: [resource(extensions: [{ schema: USER }])]) }
  end

  def test_rejects_attribute_collisions_and_invalid_types
    [ [{ name: "value", type: "string" }, { name: "Value", type: "boolean" }],
      [{ name: "emails", type: "complex", subAttributes: [{ name: "value", type: "string" }, { name: "VALUE", type: "string" }] }],
      [{ name: "x", type: "unknown" }],
      [{ name: "x", type: "string", subAttributes: [] }] ].each do |attributes|
      assert_raises(ArgumentError) { Registry.new(schemas: [schema(attributes: attributes)], resource_types: []) }
    end
  end
end
