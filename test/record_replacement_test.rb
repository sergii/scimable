# frozen_string_literal: true

require "minitest/autorun"
require "scimable/protocol/record_replacement"

class RecordReplacementTest < Minitest::Test
  Replacement = Scimable::Protocol::Patch::RecordReplacement
  Error = Scimable::Protocol::WireError
  DESCRIPTOR = { subAttributes: [
    { name: "value", mutability: "immutable" }, { name: "display", mutability: "readOnly" },
    { name: "type", mutability: "readWrite" }, { name: "primary", mutability: "readWrite" }
  ] }.freeze

  def setup
    @current = { "value" => "u1", "display" => "Server", "type" => "work", "primary" => true }.freeze
  end

  def replace(proposed, current: @current)
    Replacement.call(descriptor: DESCRIPTOR, current: current, proposed: proposed)
  end

  def reject(type, proposed)
    error = assert_raises(Error) { replace(proposed) }
    assert_equal type, error.scim_type
  end

  def test_replaces_writable_record_and_preserves_protected_fields
    assert_equal({ "value" => "u1", "display" => "Server", "type" => "home" }, replace({ "TYPE" => "home" }))
    assert_equal true, @current.fetch("primary")
    assert_equal "work", @current.fetch("type")
  end

  def test_immutable_assignment_and_explicit_equal_value
    assert_equal "u1", replace({ "VALUE" => "u1" }).fetch("value")
    assert_equal "u2", replace({ "value" => "u2" }, current: {}).fetch("value")
    reject("mutability", { "value" => "u2" })
    reject("mutability", { "value" => nil })
  end

  def test_read_only_input_is_rejected_even_when_equal
    reject("mutability", { "display" => "Server" })
    reject("mutability", { "DISPLAY" => nil })
  end

  def test_invalid_shape_unknown_and_duplicate_fields
    [nil, [], { "unknown" => true }, { "type" => "work", "TYPE" => "home" }, { type: "work" }].each do |value|
      reject("invalidValue", value)
    end
  end

  def test_explicit_false_survives
    assert_equal false, replace({ "primary" => false }).fetch("primary")
  end
end
