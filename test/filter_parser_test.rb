# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol/filter"

class FilterParserTest < Minitest::Test
  F = Scimable::Protocol::Filter
  Error = Scimable::Protocol::WireError

  def parse(input) = F::Parser.call(input)

  def reject(input)
    error = assert_raises(Error, input.inspect) { parse(input) }
    assert_equal "invalidFilter", error.scim_type
    assert_equal "Invalid filter syntax or complexity", error.message
  end

  def test_every_comparison_and_presence_operator
    %w[eq ne co sw ew gt lt ge le].each do |operator|
      node = parse(%(userName #{operator.upcase} "Ada"))
      assert_equal F::Comparison.new("userName", operator.to_sym, F::Literal.new(:string, "Ada")), node
    end
    assert_equal F::Presence.new("meta.lastModified"), parse("meta.lastModified PR")
  end

  def test_precedence_and_grouping
    result = parse('a pr or b pr and NOT(c eq true)')
    assert_equal :or, result.operator
    assert_equal F::Presence.new("a"), result.operands.first
    assert_equal :and, result.operands.last.operator
    assert_equal F::Negation.new(F::Comparison.new("c", :eq, F::Literal.new(:boolean, true))), result.operands.last.operands.last
    result = parse('(a pr or b pr) and c pr')
    assert_equal :and, result.operator
    assert_equal :or, result.operands.first.operator
    assert_equal F::Presence.new("not"), parse("not pr")
  end

  def test_value_path_keeps_same_element_predicate_group
    result = parse('active eq true and emails[type eq "work" and (value co "@example.com" or primary eq true)]')
    path = result.operands.last
    assert_instance_of F::ValuePath, path
    assert_equal "emails", path.path
    assert_equal :and, path.expression.operator
    assert_equal "type", path.expression.operands.first.path
    assert_equal :or, path.expression.operands.last.operator
  end

  def test_qualified_path_is_preserved_without_resolution
    path = "URN:ietf:params:scim:schemas:extension:enterprise:2.0:User:manager.$ref"
    assert_equal path, parse("#{path} pr").path
    assert_equal "name.givenName", parse('name.givenName eq "Ada"').path
  end

  def test_json_literals_and_exact_number_lexemes
    { 'true' => [:boolean, true], 'false' => [:boolean, false], 'null' => [:null, nil],
      '-0' => [:number, '-0'], '9007199254740993' => [:number, '9007199254740993'],
      '-1.2300e+1000' => [:number, '-1.2300e+1000'], '"\\uD83D\\uDE00"' => [:string, '😀'],
      '"a\\"b\\\\c"' => [:string, "a\"b\\c"], '"Straße"' => [:string, 'Straße'] }.each do |source, (kind, value)|
      assert_equal F::Literal.new(kind, value), parse("value eq #{source}").literal
    end
  end

  def test_parser_output_is_deeply_immutable_and_detached
    input = String.new('a eq "x" or b pr')
    result = parse(input)
    input.replace("changed")
    assert result.frozen?
    assert result.operands.frozen?
    assert result.operands.first.path.frozen?
    assert result.operands.first.literal.value.frozen?
    assert_raises(FrozenError) { result.operands << F::Presence.new("other") }
    assert_equal "x", result.operands.first.literal.value
  end

  def test_malformed_filters_fail_closed
    [nil, "", " ", "a", "a eq", "a eqtrue", 'a eq"x"', 'a eq TRUE', 'a eq 01', 'a eq +1', 'a eq 1.', 'a eq 1e', 'a eq NaN', 'a eq []', 'a eq {}',
      'a eq "x" trailing', 'a eq "x"and b pr', 'a pr or(b pr)', 'a pr b pr', 'a pr and', 'a regex "x"', 'not a pr', 'not(not(a pr)', '()', 'a[]', 'a[b[c pr]]',
      'a [b pr]', 'a[b pr].value', 'a..b pr', 'a.b.c pr', 'unknown:x pr', 'a eq "\\uD800"', 'a eq "\\uDC00"', 'a eq "\\q"', "a eq \"\xFF\"".b,
      "a\npr", "a eq \"line\nfeed\"", "a\0 pr"].each { |input| reject(input) }
  end

  def test_complexity_limits
    assert_instance_of F::Presence, parse("(" * F::MAX_DEPTH + "a pr" + ")" * F::MAX_DEPTH)
    reject("(" * (F::MAX_DEPTH + 1) + "a pr" + ")" * (F::MAX_DEPTH + 1))
    reject('a eq "' + 'x' * F::MAX_BYTES + '"')
    reject(Array.new(100, 'a pr').join(' or '))
    assert_equal 60, parse(Array.new(60, 'a pr').join(' or ')).operands.size
  end

  def test_space_and_tab_between_operators
    assert_equal F::Presence.new("a"), parse(" \ta\tpr \t")
    assert_equal F::Presence.new("a"), parse("( a pr )")
    assert_equal F::Negation.new(F::Presence.new("a")), parse("not (a pr)")
  end
end
