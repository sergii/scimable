# frozen_string_literal: true

require "minitest/autorun"
require "scimable/testing/group_adapter_contract"
require_relative "../experiments/scimitar/group_store"
require_relative "support/group_contract_fixture"

class GroupAdapterContractTest < Minitest::Test
  include Scimable::Testing::GroupAdapterContract
  include GroupContractFixture

  def scimable_group_contract_fixture
    scopes = group_contract_scopes
    users = group_contract_users(scopes).transform_keys { |scope| [scope.tenant_key, scope.directory_key] }
    adapter = GroupsFixture::Store.new(resolve_member: ->(scope:, member_id:) {
      users.fetch([scope.tenant_key, scope.directory_key], []).include?(member_id)
    })
    { adapter: adapter, scopes: scopes, members: group_contract_members, not_found: GroupsFixture::NotFound }
  end
end

class GroupAdapterContractNegativeTest < Minitest::Test
  def test_contract_detects_scope_leaking_adapter
    probe = GroupAdapterContractTest.new("test_scimable_contract_scoped_group_reads")
    fixture = probe.scimable_group_contract_fixture
    adapter = fixture.fetch(:adapter)
    primary = fixture.fetch(:scopes).fetch(:primary)
    fixture[:adapter] = ->(**arguments) { adapter.call(**arguments.merge(scope: primary)) }
    probe.define_singleton_method(:scimable_group_contract_fixture) { fixture }
    assert_raises(Minitest::Assertion) { probe.test_scimable_contract_scoped_group_reads }
  end

  def test_contract_detects_partial_write_before_validation_failure
    probe = GroupAdapterContractTest.new("test_scimable_contract_batch_rejection_leaves_state_unchanged")
    fixture = probe.scimable_group_contract_fixture
    adapter = fixture.fetch(:adapter)
    fixture[:adapter] = ->(**arguments) {
      if arguments[:operation] == :patch && arguments[:payload].key?(:operations)
        adapter.call(**arguments.merge(payload: arguments[:payload][:operations].first))
      end
      adapter.call(**arguments)
    }
    probe.define_singleton_method(:scimable_group_contract_fixture) { fixture }
    assert_raises(Minitest::Assertion) { probe.test_scimable_contract_batch_rejection_leaves_state_unchanged }
  end
end
