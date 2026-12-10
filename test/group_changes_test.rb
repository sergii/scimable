# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class GroupChangesTest < Minitest::Test
  parallelize_me!

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "one")
    @lookups = []
    @changes = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) {
      @lookups << [scope, member_id]
      scope.equal?(@scope) && %w[a b c].include?(member_id)
    })
    @original = { id: String.new("g1"), display_name: String.new("Team"), member_ids: [String.new("a")] }
  end

  def test_replacement_uses_caller_id_and_deduplicates
    id = String.new("g2")
    row = @changes.replacement(scope: @scope, id: id, payload: { display_name: "Team", member_ids: %w[a b a] })
    assert_equal({ id: "g2", display_name: "Team", member_ids: %w[a b] }, row)
    assert_equal [[@scope, "a"], [@scope, "b"]], @lookups
    id.replace("changed")
    assert_equal "g2", row.fetch(:id)
    assert row.frozen?
  end

  def test_patch_order_and_immutable_snapshots
    row = @changes.patch(scope: @scope, original: @original, payload: { operations: [
      { remove: ["a"] }, { add: %w[b c] }, { display_name: "New" }, { add: ["a"] }
    ] })
    assert_equal %w[b c a], row.fetch(:member_ids)
    assert_equal "New", row.fetch(:display_name)
    assert_equal ["a"], @original.fetch(:member_ids)
    @original.fetch(:id).replace("changed")
    assert_equal "g1", row.fetch(:id)
    assert row.fetch(:id).frozen?
    assert row.fetch(:member_ids).all?(&:frozen?)
  end

  def test_invalid_late_change_does_not_modify_input
    assert_raises(Scimable::InvalidRequest) do
      @changes.patch(scope: @scope, original: @original, payload: { operations: [
        { display_name: "New" }, { add: ["foreign"] }
      ] })
    end
    assert_equal({ id: "g1", display_name: "Team", member_ids: ["a"] }, @original)
  end

  def test_scope_is_required_even_when_no_members_are_changed
    assert_raises(Scimable::InvalidScope) { @changes.patch(scope: nil, original: @original, payload: { display_name: "New" }) }
    assert_raises(Scimable::InvalidScope) { @changes.replacement(scope: nil, id: "g1", payload: { display_name: "New" }) }
    assert_empty @lookups
  end

  def test_rejects_unknown_attributes_and_invalid_batch
    [{ id: "forged" }, { operations: [] }, { operations: Array.new(101) { { add: ["a"] } } },
      { operations: [{ operations: [{ add: ["a"] }] }] }, { operations: [{ add: ["a"] }], add: ["b"] },
      { add: ["a"], remove: ["a"] }, { member_ids: nil }].each do |payload|
      assert_raises(Scimable::InvalidRequest) { @changes.patch(scope: @scope, original: @original, payload: payload) }
    end
    assert_empty @lookups
  end

  def test_does_not_resolve_unchanged_members_for_rename
    row = @changes.patch(scope: @scope, original: @original, payload: { display_name: "New" })
    assert_empty @lookups
    assert_equal ["a"], row.fetch(:member_ids)
    @original.fetch(:member_ids).first.replace("changed")
    assert_equal ["a"], row.fetch(:member_ids)
  end
end
