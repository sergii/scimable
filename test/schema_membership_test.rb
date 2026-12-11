# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol/schema_membership"

class SchemaMembershipTest < Minitest::Test
  Membership = Scimable::Protocol::Patch::SchemaMembership
  Error = Scimable::Protocol::WireError
  CORE = "urn:example:core:User"
  EXT = "urn:example:extension:User"
  REQUIRED = "urn:example:required:User"
  Registry = Data.define(:schemas)

  def setup
    attributes = [{ name: "department" }, { name: "details", type: "complex", subAttributes: [
      { name: "code", mutability: "immutable" }, { name: "note", mutability: "readOnly" }
    ] }]
    registry = Registry.new({ EXT => { attributes: attributes }, REQUIRED => { attributes: [] } })
    resource = { schema: CORE, schemaExtensions: [{ schema: EXT, required: false }, { schema: REQUIRED, required: true }] }
    @row = { "schemas" => [CORE, REQUIRED], "id" => "u1" }
    @membership = Membership.new(registry: registry, resource: resource, snapshot: @row)
  end

  def reject(type, verb, value)
    before = Marshal.load(Marshal.dump(@row))
    error = assert_raises(Error) { @membership.transition!(verb, value) }
    assert_equal type, error.scim_type
    assert_equal before, @row
  end

  def test_activation_and_canonical_case
    assert_equal EXT, @membership.extension_id(EXT.upcase)
    assert_nil @membership.extension_id(CORE)
    assert_nil @membership.extension_id("unknown")
    @membership.transition!(:add, [EXT.upcase])
    assert_equal [CORE, REQUIRED, EXT], @row.fetch("schemas")
    @membership.activate!(EXT)
    assert_equal [CORE, REQUIRED, EXT], @row.fetch("schemas")
  end

  def test_removing_optional_extension_deletes_its_data
    @membership.activate!(EXT)
    @row[EXT] = { "department" => "Engineering" }
    @membership.transition!(:replace, [CORE, REQUIRED])
    refute @row.key?(EXT)
    assert_equal [CORE, REQUIRED], @row.fetch("schemas")
    assert_equal "u1", @row.fetch("id")
  end

  def test_core_and_required_extension_cannot_be_removed
    reject("mutability", :replace, [REQUIRED])
    reject("mutability", :replace, [CORE])
    reject("mutability", :remove, nil)
  end

  def test_unregistered_invalid_or_duplicate_schemas_fail_closed
    [nil, EXT, ["unknown"], [EXT, EXT.upcase], [false]].each { |input| reject("invalidValue", :add, input) }
    error = assert_raises(Error) { @membership.activate!("unknown") }
    assert_equal "invalidPath", error.scim_type
  end

  def test_protected_descendants_prevent_extension_removal
    @membership.activate!(EXT)
    %w[code note].each do |name|
      @row[EXT] = { "details" => { name => false } }
      reject("mutability", :replace, [CORE, REQUIRED])
    end
  end
end
