# frozen_string_literal: true

require "minitest/autorun"
require_relative "../../tools/quintable/lib/quintable/lean_audit"

class LeanAuditTest < Minitest::Test
  Audit = Quintable::LeanAudit

  def test_exact_named_audit
    output = "'Demo.a' does not depend on any axioms\n'Demo.b' depends on axioms: [propext, Quot.sound]\n"
    assert_equal({ "Demo.a" => [], "Demo.b" => %w[propext Quot.sound] }, Audit.parse(output, %w[Demo.a Demo.b]))
  end

  def test_rejects_sorry_and_custom_axioms
    %w[sorryAx Demo.magic].each do |axiom|
      assert_raises(ArgumentError) { Audit.parse("'Demo.a' depends on axioms: [#{axiom}]", ["Demo.a"]) }
    end
  end

  def test_rejects_missing_duplicate_and_malformed_output
    line = "'Demo.a' does not depend on any axioms"
    ["", "#{line}\n#{line}", "'Demo.a' proved", "'Demo.a_extra' does not depend on any axioms"].each do |output|
      assert_raises(ArgumentError) { Audit.parse(output, ["Demo.a"]) }
    end
  end

  def test_rejects_invalid_theorem_names
    [[], ["Demo.a", "Demo.a"], ["Demo.a'"], [nil]].each do |names|
      assert_raises(ArgumentError) { Audit.parse("", names) }
    end
  end
end
