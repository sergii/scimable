# frozen_string_literal: true

require "minitest/autorun"
require_relative "group_store"

class GroupStoreTest < Minitest::Test
  parallelize_me!

  def setup
    @scopes = {
      "a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one"),
      "a-two" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "read-only" => Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    }
    @users = { %w[a one] => %w[shared local], %w[b one] => %w[shared foreign], %w[a two] => %w[shared remote] }
    @gateway = Scimable::Provisioning.new(
      resolve_scope: ->(credential) { @scopes[credential] },
      authorize: ->(scope:, operation:, **) { !scope.equal?(@scopes["read-only"]) || %i[list fetch].include?(operation) },
      adapter: GroupsFixture::Store.new(resolve_member: ->(scope:, member_id:) {
        @users.fetch([scope.tenant_key, scope.directory_key], []).include?(member_id)
      })
    )
  end

  def request(operation, token: "a", **arguments)
    @gateway.call(credential: token, operation: operation, **arguments)
  end

  def create(token: "a", members: ["shared"], name: "Engineering")
    request(:create, token: token, payload: { display_name: name, member_ids: members })
  end

  def fetch(group, token: "a")
    request(:fetch, token: token, resource_id: group.fetch(:id))
  end

  def patch(group, **payload)
    request(:patch, resource_id: group.fetch(:id), payload: payload)
  end

  def test_create_list_fetch_and_scope_isolation
    first = create
    second = create(token: "b")
    third = create(token: "a-two")
    { "a" => first, "b" => second, "a-two" => third }.each do |token, own|
      assert_equal [own], request(:list, token: token)
      assert_equal own, fetch(own, token: token)
      ([first, second, third] - [own]).each do |other|
        assert_raises(GroupsFixture::NotFound) { fetch(other, token: token) }
      end
    end
    assert_equal 3, [first, second, third].map { |row| row.fetch(:id) }.uniq.size
  end

  def test_replace_preserves_id_and_can_clear_members
    group = create
    updated = request(:replace, resource_id: group.fetch(:id), payload: { display_name: "New", member_ids: [] })
    assert_equal group.fetch(:id), updated.fetch(:id)
    assert_equal "New", updated.fetch(:display_name)
    assert_empty updated.fetch(:member_ids)
    assert_equal updated, fetch(group)
  end

  def test_incremental_changes_are_idempotent
    group = create
    updated = patch(group, add: %w[local local], remove: ["shared"])
    assert_equal ["local"], updated.fetch(:member_ids)
    assert_equal updated, patch(group, add: ["local"], remove: ["shared"])
    assert_empty patch(group, member_ids: []).fetch(:member_ids)
  end

  def test_invalid_member_changes_do_not_write_partial_state
    group = create
    %w[foreign remote missing].each do |member|
      assert_raises(Scimable::InvalidRequest) { create(members: ["shared", member]) }
      assert_raises(Scimable::InvalidRequest) { patch(group, display_name: "Changed", add: ["local", member]) }
      assert_raises(Scimable::InvalidRequest) do
        request(:replace, resource_id: group.fetch(:id), payload: { display_name: "Changed", member_ids: [member] })
      end
      assert_equal group, fetch(group)
      assert_equal [group], request(:list)
    end
  end

  def test_cross_scope_mutations_are_not_found
    group = create
    %w[b a-two].each do |token|
      assert_raises(GroupsFixture::NotFound) { request(:patch, token: token, resource_id: group.fetch(:id), payload: { add: ["shared"] }) }
      assert_raises(GroupsFixture::NotFound) { request(:replace, token: token, resource_id: group.fetch(:id), payload: { display_name: "Other" }) }
      assert_raises(GroupsFixture::NotFound) { request(:remove, token: token, resource_id: group.fetch(:id)) }
    end
    assert_equal group, fetch(group)
  end

  def test_delete_removes_only_group_not_users_or_other_groups
    group = create
    second = create
    before = Marshal.load(Marshal.dump(@users))
    assert_equal true, request(:remove, resource_id: group.fetch(:id))
    assert_raises(GroupsFixture::NotFound) { fetch(group) }
    assert_raises(GroupsFixture::NotFound) { request(:remove, resource_id: group.fetch(:id)) }
    assert_equal [second], request(:list)
    assert_equal before, @users
  end

  def test_authentication_and_authorization_precede_mutations
    group = create
    assert_equal group, fetch(group, token: "read-only")
    { "unknown" => Scimable::Unauthorized, "read-only" => Scimable::Forbidden }.each do |token, error|
      assert_raises(error) { create(token: token) }
      assert_raises(error) { request(:patch, token: token, resource_id: group.fetch(:id), payload: { add: ["local"] }) }
      assert_raises(error) { request(:replace, token: token, resource_id: group.fetch(:id), payload: { display_name: "Other" }) }
      assert_raises(error) { request(:remove, token: token, resource_id: group.fetch(:id)) }
    end
    assert_equal group, fetch(group)
  end

  def test_rejects_invalid_payloads_and_query
    group = create
    [{}, { id: "forged" }, { tenant_key: "b" }, { display_name: " " }, { member_ids: nil },
     { member_ids: ["local"], add: ["shared"] }, { add: ["local"], remove: ["local"] }].each do |payload|
      assert_raises(Scimable::InvalidRequest) { patch(group, **payload) }
    end
    assert_raises(Scimable::InvalidRequest) { create(name: nil) }
    assert_raises(Scimable::InvalidRequest) { request(:list, query: { filter: "unsupported" }) }
    assert_equal group, fetch(group)
  end

  def test_returned_values_cannot_mutate_storage
    name = String.new("Engineering")
    member = String.new("shared")
    group = create(name: name, members: [member])
    name.replace("Other")
    member.replace("foreign")
    assert_equal "Engineering", group.fetch(:display_name)
    assert_equal ["shared"], group.fetch(:member_ids)
    assert_raises(FrozenError) { group[:id] = "forged" }
    assert_raises(FrozenError) { group.fetch(:display_name).replace("Other") }
    assert_raises(FrozenError) { group.fetch(:member_ids).first.replace("Other") }
    assert_raises(FrozenError) { group.fetch(:member_ids) << "foreign" }
    assert_raises(FrozenError) { request(:list).clear }
    assert_equal group, fetch(group)
  end

  def test_ordered_operations_apply_as_one_change
    group = create
    updated = patch(group, operations: [
      { remove: ["shared"] }, { add: ["local"] },
      { add: ["shared"] }, { display_name: "Renamed" }
    ])
    assert_equal %w[local shared], updated.fetch(:member_ids)
    assert_equal "Renamed", updated.fetch(:display_name)
    assert_equal group.fetch(:id), updated.fetch(:id)
    assert_equal updated, fetch(group)
  end

  def test_ordered_replacement_then_add_and_remove
    group = create
    updated = patch(group, operations: [
      { member_ids: [] }, { add: ["local", "shared"] }, { remove: ["local"] }
    ])
    assert_equal ["shared"], updated.fetch(:member_ids)
    assert_equal updated, fetch(group)
  end

  def test_late_failure_rolls_back_every_operation
    group = create
    %w[foreign remote missing].each do |member|
      assert_raises(Scimable::InvalidRequest) do
        patch(group, operations: [
          { display_name: "Changed" }, { remove: ["shared"] }, { add: [member] }
        ])
      end
      assert_equal group, fetch(group)
    end
    assert_raises(Scimable::InvalidRequest) do
      patch(group, operations: [{ add: ["local"] }, { id: "forged" }])
    end
    assert_equal group, fetch(group)
  end

  def test_rejects_invalid_operation_batches
    group = create
    [{ operations: [] }, { operations: nil }, { operations: {} },
     { operations: [nil] }, { operations: [{}] },
     { operations: [{ operations: [{ add: ["local"] }] }] },
     { operations: [{ add: ["local"] }], display_name: "Mixed" },
     { operations: Array.new(101) { { add: ["local"] } } }].each do |payload|
      assert_raises(Scimable::InvalidRequest) { patch(group, **payload) }
      assert_equal group, fetch(group)
    end
  end

  def test_ordered_changes_are_subject_to_group_authorization_and_scope
    group = create
    payload = { operations: [{ display_name: "Changed" }] }
    assert_raises(Scimable::Forbidden) do
      request(:patch, token: "read-only", resource_id: group.fetch(:id), payload: payload)
    end
    %w[b a-two].each do |token|
      assert_raises(GroupsFixture::NotFound) do
        request(:patch, token: token, resource_id: group.fetch(:id), payload: payload)
      end
    end
    assert_equal group, fetch(group)
  end

end
