# frozen_string_literal: true

require "minitest/autorun"
require "scimable/testing/group_adapter_contract"
require_relative "sqlite_group_storage"

class CrmableGroupAdapterContractTest < Minitest::Test
  include Scimable::Testing::GroupAdapterContract

  def scimable_group_contract_fixture
    @db = SQLite3::Database.new(":memory:")
    storage = GroupsFixture::SqliteStorage.new(@db)
    scopes = { primary: Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      foreign_tenant: Scimable::Scope.new(tenant_key: "b", directory_key: "one"),
      sibling_directory: Scimable::Scope.new(tenant_key: "a", directory_key: "two") }
    { primary: %w[shared local], foreign_tenant: %w[shared foreign], sibling_directory: %w[shared remote] }.each do |key, ids|
      ids.each { |id| storage.register_user(scopes.fetch(key), id) }
    end
    adapter = GroupsFixture::Store.new(resolve_member: storage.method(:member_exists?), storage: storage)
    { adapter: adapter, scopes: scopes, not_found: GroupsFixture::NotFound,
      members: { shared: "shared", local: "local", foreign: "foreign", sibling: "remote", missing: "absent" } }
  end

  def teardown
    @db&.close
  end
end
