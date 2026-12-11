# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol"

class FilterEvaluatorTest < Minitest::Test
  P = Scimable::Protocol
  F = P::Filter
  EXT = "urn:example:extension:2.0:User"

  def setup
    builtins = P::BuiltInSchemas.registry(users: { external_ids: true, profile_attributes: true,
      enterprise_attributes: false, groups_path: nil }, groups: nil)
    schema = P::SchemaDefinition.define(id: EXT, name: "Custom") do |builder|
      builder.attribute("userName", case_exact: true)
      builder.attribute("count", type: "integer")
      builder.attribute("amount", type: "decimal")
      builder.attribute("blob", type: "binary")
      builder.attribute("secret", mutability: "writeOnly")
      builder.attribute("hidden", returned: "never")
      builder.attribute("link", type: "reference")
    end
    resource = builtins.resource_types.fetch("User").merge(schemaExtensions: [{ schema: EXT, required: false }])
    registry = P::SchemaRegistry.new(schemas: builtins.schemas.values + [schema], resource_types: [resource], external_id_resources: ["User"])
    @compiler = F::Compiler.new(registry: registry, resource_type: "User")
    @row = { "userName" => "Straße", "active" => false, "externalId" => "Case", "name" => { "givenName" => "Ada" },
      "emails" => [{ "type" => "work", "value" => "ada@other.invalid" }, { "type" => "home", "value" => "ada@example.invalid" }],
      "meta" => { "created" => "2026-12-10T12:00:00+02:00" },
      EXT => { "userName" => "Exact", "count" => 9007199254740993, "amount" => 0.1, "blob" => "Zg", "link" => "Users/abc" } }
  end

  def matches(filter, row = @row)
    @compiler.compile(filter).match?(row)
  end

  def test_case_folding_and_namespace_identity
    assert matches('USERNAME EQ "STRASSE"')
    assert matches('userName sw "str"')
    assert matches('userName ew "SSE"')
    assert matches('userName co "RAß"')
    assert matches('userName gt "aaa"')
    assert matches('userName ge "STRASSE"')
    assert matches('userName lt "zzz"')
    assert matches('userName le "strasse"')
    assert matches(%(#{EXT.upcase}:USERNAME eq "Exact"))
    refute matches(%(#{EXT}:userName eq "exact"))
    refute matches('externalId eq "case"')
    assert matches('name.givenName eq "ada"')
  end

  def test_correlated_value_paths_and_existential_comparisons
    assert matches('emails.type eq "work" and emails.value co "@example.invalid"')
    refute matches('emails[type eq "work" and value co "@example.invalid"]')
    assert matches('emails[type eq "home" and value co "@example.invalid"]')
    assert matches('emails[type ne "work"]')
    assert matches('not(emails[type eq "work" and value co "@example.invalid"])')
    assert matches('emails.type ne "work"')
    refute matches('not(emails.type eq "work")')
  end

  def test_presence_and_explicit_null_policy
    assert matches('active pr')
    assert matches('active eq false')
    refute matches('active eq null')
    assert matches('active ne null')
    refute matches('title pr')
    assert matches('title eq null')
    refute matches('title ne "other"')
    assert matches('not(title eq "other")')
    assert matches('emails.value eq null', @row.merge("emails" => []))
    refute matches('title pr', @row.merge("title" => ""))
    assert matches('title eq ""', @row.merge("title" => ""))
  end

  def test_numeric_and_temporal_comparisons
    assert matches("#{EXT}:count eq 9007199254740993")
    refute matches("#{EXT}:count eq 9007199254740992")
    assert matches("#{EXT}:count gt 9007199254740992")
    assert matches("#{EXT}:amount eq 1e-1")
    refute matches("#{EXT}:amount eq 0.10000000000000001")
    assert matches('meta.created eq "2026-12-10T10:00:00Z"')
    assert matches('meta.created lt "2026-12-10T10:00:01Z"')
    assert matches(%(#{EXT}:blob eq "Zg=="))
    assert matches(%(#{EXT}:link eq "Users/abc"))
    refute matches(%(#{EXT}:link eq "users/abc"))
  end

  def test_invalid_operators_types_and_sensitive_paths_fail_at_compile_time
    [ 'unknown pr', 'active eq "false"', 'active gt false', 'active co true', 'name eq "Ada"', 'emails eq null',
      'name[givenName pr]', 'emails[active pr]', 'emails[name.givenName pr]', 'emails[type gt null]',
      "#{EXT}:secret pr", "#{EXT}:hidden eq null", "#{EXT}:count eq 1.0", "#{EXT}:count eq 1e1",
      "#{EXT}:amount eq 1e129", "#{EXT}:count eq #{'9' * 129}", %(#{EXT}:blob gt "Zg=="),
      %(#{EXT}:link co "Users"), 'meta.created eq "2026-12-10T10:00:00"' ].each do |filter|
      error = assert_raises(P::WireError, filter) { @compiler.compile(filter) }
      assert_equal "invalidFilter", error.scim_type
    end
  end

  def test_encountered_invalid_snapshot_values_are_errors_not_false
    assert_raises(TypeError) { matches('not(active eq true)', @row.merge("active" => "false")) }
    assert_raises(TypeError) { matches('emails[type pr]', @row.merge("emails" => "bad")) }
    assert_raises(TypeError) { matches('name.givenName pr', @row.merge("name" => [])) }
    assert_raises(TypeError) { matches('active pr', []) }
    assert_raises(TypeError) { matches('emails.value pr', @row.merge("emails" => Array.new(1001, { "value" => "x" }))) }
  end

  def test_work_and_byte_budgets_and_reuse
    plan = @compiler.compile('emails[type eq "missing"]')
    assert plan.frozen?
    refute plan.match?(@row)
    assert plan.match?(@row.merge("emails" => [{ "type" => "missing" }]))
    rows = Array.new(1000) { { "type" => "work" } }
    # Force full traversal instead of short circuiting on the first value.
    costly = @compiler.compile('emails[' + Array.new(20, 'type ne "missing"').join(' and ') + ' and type eq "missing"]')
    assert_raises(TypeError) { costly.match?(@row.merge("emails" => rows)) }
    assert_raises(TypeError) { matches('emails.value pr', @row.merge("emails" => Array.new(9, { "value" => "a" * 131072 }))) }
    refute plan.match?(@row)
  end
end
