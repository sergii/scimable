# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class PatchParserTest < Minitest::Test
  P = Scimable::Protocol
  PATCH = P::Patch
  EXT = P::EnterpriseUserAttributes::URN

  def setup
    registry = P::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: true,
      enterprise_attributes: true, groups_path: nil }, groups: { external_ids: false })
    @paths = PATCH::PathParser.new(registry: registry, resource_type: "User")
    @parser = PATCH::Parser.new(registry: registry, resource_type: "User")
  end

  def parse(*operations)
    @parser.parse(JSON.generate("schemas" => [PATCH::SCHEMA], "Operations" => operations))
  end

  def rejected(type, &block)
    error = assert_raises(P::WireError, &block)
    assert_equal type, error.scim_type
  end

  def test_simple_and_qualified_paths
    path = @paths.parse("NAME.GIVENNAME")
    assert_equal %w[name givenName], path.resolution.segments
    assert_nil path.selector
    path = @paths.parse("#{EXT.upcase}:MANAGER.VALUE")
    assert_equal EXT, path.resolution.schema_id
    assert_equal %w[manager value], path.resolution.segments
  end

  def test_filtered_suffix_and_literal_brackets
    path = @paths.parse('emails[type eq "work" and value co "[x]"].VALUE')
    assert_equal %w[emails value], path.resolution.segments
    assert path.selector.match?({ "type" => "work", "value" => "a[x]b" })
    refute path.selector.match?({ "type" => "home", "value" => "a[x]b" })
    refute path.selector.match?({ "type" => "work", "value" => "a" })
    assert path.frozen?
    assert path.selector.frozen?
    whole = @paths.parse('emails[type eq "work"]')
    assert_equal ["emails"], whole.resolution.segments
  end

  def test_invalid_paths_fail_closed
    [nil, "", "x" * 2049, "externalId", "emails[0]", "emails[]", "emails[active pr]", "emails[type gt true]",
      "emails[type pr].missing", "emails[type pr].value.extra", "emails[type pr] .value", "emails[type pr]garbage",
      "emails [type pr]", "emails[type pr", 'emails[type eq "x]'].each do |path|
      rejected("invalidPath") { @paths.parse(path) }
    end
    ["name[givenName pr]", "emails[type[foo pr]]", "emails.value[type pr]", "#{EXT}:unknown"].each do |path|
      rejected("invalidPath") { @paths.parse(path) }
    end
  end

  def test_ordered_immutable_commands_and_pathless_value
    set = parse({ "op" => "ADD", "value" => { "name" => { "givenName" => "Ada" } } },
      { "op" => "replace", "path" => 'emails[type eq "work"].value', "value" => "a@example.invalid" },
      { "op" => "remove", "path" => "title" }, { "op" => "replace", "path" => "active", "value" => false })
    assert_equal %i[add replace remove replace], set.operations.map(&:verb)
    assert_nil set.operations.first.path
    assert_equal "Ada", set.operations.first.value.dig("name", "givenName")
    assert_nil set.operations[2].value
    assert_equal false, set.operations.last.value
    assert set.frozen?
    assert_raises(FrozenError) { set.operations.clear }
    assert_raises(FrozenError) { set.operations.first.value["name"]["givenName"].replace("Other") }
    assert_raises(FrozenError) { set.operations[1].value.replace("Other") }
  end

  def test_invalid_operation_shapes_and_duplicate_keys
    rejected("invalidSyntax") { parse }
    rejected("invalidSyntax") { parse({ "op" => "move", "path" => "title" }) }
    rejected("invalidPath") { parse({ "op" => "remove" }) }
    rejected("invalidSyntax") { parse({ "op" => "remove", "path" => "title", "value" => nil }) }
    rejected("invalidValue") { parse({ "op" => "replace", "path" => "title" }) }
    rejected("invalidValue") { parse({ "op" => "add", "value" => [] }) }
    rejected("invalidValue") { parse({ "op" => "add", "value" => {} }) }
    rejected("invalidSyntax") { parse({ "op" => "add", "OP" => "remove", "path" => "title", "value" => "x" }) }
    rejected("invalidValue") { parse({ "op" => "add", "value" => { "title" => "x", "TITLE" => "y" } }) }
    rejected("invalidPath") { parse({ "op" => "replace", "path" => nil, "value" => "x" }) }
    rejected("invalidSyntax") { @parser.parse('{"schemas":[],"schemas":[],"Operations":[]}') }
    rejected("invalidSyntax") { @parser.parse(JSON.generate("schemas" => [PATCH::SCHEMA], "Operations" => [], "extra" => true)) }
  end

  def test_limits_and_explicit_null
    operation = { "op" => "replace", "path" => "title", "value" => nil }
    assert_nil parse(operation).operations.first.value
    assert_equal 100, parse(*Array.new(100, operation)).operations.size
    rejected("invalidSyntax") { parse(*Array.new(101, operation)) }
    deep = 17.times.reduce("x") { |value, _| [value] }
    rejected("invalidValue") { parse(operation.merge("value" => deep)) }
    rejected("invalidValue") { parse(operation.merge("value" => Array.new(10_001, false))) }
    rejected("invalidSyntax") { @parser.parse(" " * (P::GroupWire::MAX_BODY + 1)) }
  end

  def test_group_paths_and_separate_resource_schema
    registry = P::BuiltInSchemas.registry(users: nil, groups: { external_ids: false })
    parser = PATCH::PathParser.new(registry: registry, resource_type: "Group")
    path = parser.parse('members[value eq "u1"]')
    assert path.selector.match?({ "value" => "u1" })
    refute path.selector.match?({ "value" => "U1" })
    rejected("invalidPath") { parser.parse("userName") }
  end
end
