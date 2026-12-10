# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "group_store"
require_relative "sqlite_group_storage"

class SqliteGroupStoreTest < Minitest::Test
  parallelize_me!

  def setup
    @directory = Dir.mktmpdir("scimable-groups-")
    @path = File.join(@directory, "groups.sqlite3")
    @db = SQLite3::Database.new(@path)
    @storage = GroupsFixture::SqliteStorage.new(@db)
    @scopes = { "a" => scope("a", "one"), "b" => scope("b", "one"), "a-two" => scope("a", "two") }
    { "a" => %w[shared local], "b" => %w[shared foreign], "a-two" => %w[shared remote] }.each do |token, members|
      members.each { |id| @storage.register_user(@scopes.fetch(token), id) }
    end
    @gateway = gateway(@storage)
  end

  def teardown
    @db&.close
    FileUtils.remove_entry(@directory) if @directory
  end

  def scope(tenant, directory)
    Scimable::Scope.new(tenant_key: tenant, directory_key: directory)
  end

  def gateway(storage, resolver: storage.method(:member_exists?))
    Scimable::Provisioning.new(resolve_scope: ->(token) { @scopes[token] },
      authorize: ->(**) { true }, adapter: GroupsFixture::Store.new(resolve_member: resolver, storage: storage))
  end

  def request(operation, token: "a", **arguments)
    @gateway.call(credential: token, operation: operation, **arguments)
  end

  def create(token: "a", members: ["shared"])
    request(:create, token: token, payload: { display_name: "Engineering", member_ids: members })
  end

  def patch(group, **payload)
    request(:patch, resource_id: group.fetch(:id), payload: payload)
  end

  def fetch(group, token: "a")
    request(:fetch, token: token, resource_id: group.fetch(:id))
  end

  def test_persistence_survives_reopening_connection
    original = create(members: %w[local shared])
    updated = patch(original, operations: [{ remove: ["local"] }, { add: ["local"] }, { display_name: "New" }])
    @db.close
    @db = SQLite3::Database.new(@path)
    @storage = GroupsFixture::SqliteStorage.new(@db)
    @gateway = gateway(@storage)
    assert_equal updated, fetch(original)
    assert_equal %w[shared local], fetch(original).fetch(:member_ids)
    assert_equal [updated], request(:list)
    assert fetch(original).frozen?
    assert fetch(original).fetch(:member_ids).all?(&:frozen?)
  end

  def test_scoped_reads_writes_and_member_resolution
    own = create
    other = create(token: "b")
    sibling = create(token: "a-two")
    assert_equal [own], request(:list)
    assert_equal [other], request(:list, token: "b")
    assert_equal [sibling], request(:list, token: "a-two")
    %w[b a-two].each do |token|
      assert_raises(GroupsFixture::NotFound) { fetch(own, token: token) }
      assert_raises(GroupsFixture::NotFound) { request(:remove, token: token, resource_id: own.fetch(:id)) }
      assert_raises(GroupsFixture::NotFound) { request(:patch, token: token, resource_id: own.fetch(:id), payload: { add: ["shared"] }) }
    end
    %w[foreign remote missing].each do |id|
      assert_raises(Scimable::InvalidRequest) { patch(own, add: [id]) }
    end
    assert_equal own, fetch(own)
  end

  def test_foreign_key_rejects_cross_scope_even_if_resolver_is_wrong
    own = create
    @gateway = gateway(@storage, resolver: ->(**) { true })
    assert_raises(SQLite3::ConstraintException) do
      patch(own, display_name: "Must roll back", member_ids: %w[local foreign])
    end
    assert_equal own, fetch(own)
    assert_equal [own], request(:list)
    refute @db.transaction_active?
  end

  def test_failed_write_rolls_back_group_name_and_memberships
    own = create
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_local BEFORE INSERT ON fixture_group_members
      WHEN NEW.member_id = 'local'
      BEGIN SELECT RAISE(ABORT, 'synthetic late failure'); END;
    SQL
    assert_raises(SQLite3::ConstraintException) do
      patch(own, operations: [{ display_name: "Changed" }, { remove: ["shared"] }, { add: ["local"] }])
    end
    assert_equal own, fetch(own)
    refute @db.transaction_active?
    @db.execute("DROP TRIGGER reject_local")
    assert_equal ["local"], patch(own, member_ids: ["local"]).fetch(:member_ids)
  end

  def test_delete_group_cascades_only_memberships
    own = create
    other = create
    assert_equal true, request(:remove, resource_id: own.fetch(:id))
    assert_raises(GroupsFixture::NotFound) { fetch(own) }
    assert_equal other, fetch(other)
    assert @storage.member_exists?(scope: @scopes.fetch("a"), member_id: "shared")
    assert_equal 0, @db.get_first_value("SELECT COUNT(*) FROM fixture_group_members WHERE group_id = ?", [own.fetch(:id)])
  end

  def test_same_group_identifier_isolated_at_storage_boundary
    id = "same-id".freeze
    a, b = @scopes.values_at("a", "b")
    @storage.transaction do
      @storage.insert(a, { id: id, display_name: "A", member_ids: ["local"] })
      @storage.insert(b, { id: id, display_name: "B", member_ids: ["foreign"] })
    end
    assert_equal "A", request(:fetch, resource_id: id).fetch(:display_name)
    assert_equal "B", request(:fetch, token: "b", resource_id: id).fetch(:display_name)
    request(:remove, resource_id: id)
    assert_equal ["foreign"], request(:fetch, token: "b", resource_id: id).fetch(:member_ids)
  end
  def test_concurrent_writer_must_retry_after_transaction_commits
    own = create(members: [])
    other_db = SQLite3::Database.new(@path)
    other_storage = GroupsFixture::SqliteStorage.new(other_db)
    other_db.busy_timeout = 0
    other_gateway = gateway(other_storage)
    @storage.transaction do
      @storage.replace(@scopes.fetch("a"), own.merge(member_ids: ["shared"]))
      assert_raises(SQLite3::BusyException) do
        other_gateway.call(credential: "a", operation: :patch, resource_id: own.fetch(:id), payload: { add: ["local"] })
      end
      refute other_db.transaction_active?
    end
    updated = other_gateway.call(credential: "a", operation: :patch, resource_id: own.fetch(:id), payload: { add: ["local"] })
    assert_equal %w[shared local], updated.fetch(:member_ids)
    assert_equal updated, fetch(own)
  ensure
    other_db&.close
  end

  def test_user_deletion_requires_explicit_membership_cleanup
    own = create
    assert_raises(SQLite3::ConstraintException) do
      @db.execute("DELETE FROM fixture_users WHERE tenant = ? AND directory = ? AND id = ?", %w[a one shared])
    end
    assert_equal own, fetch(own)
    patch(own, remove: ["shared"])
    @db.execute("DELETE FROM fixture_users WHERE tenant = ? AND directory = ? AND id = ?", %w[a one shared])
    refute @storage.member_exists?(scope: @scopes.fetch("a"), member_id: "shared")
    assert @storage.member_exists?(scope: @scopes.fetch("b"), member_id: "shared")
  end

  def test_multi_statement_writes_require_transaction
    row = { id: "unsafe", display_name: "Unsafe", member_ids: ["local"] }
    assert_raises(Scimable::InvalidRequest) { @storage.insert(@scopes.fetch("a"), row) }
    own = create
    assert_raises(Scimable::InvalidRequest) { @storage.replace(@scopes.fetch("a"), own.merge(member_ids: [])) }
    assert_raises(Scimable::InvalidRequest) { @storage.delete(@scopes.fetch("a"), own.fetch(:id)) }
    assert_equal [own], request(:list)
  end

end
