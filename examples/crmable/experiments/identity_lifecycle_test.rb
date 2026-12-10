# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "sqlite_group_storage"
require_relative "identity_lifecycle"

class IdentityLifecycleTest < Minitest::Test
  parallelize_me!

  def setup
    @directory = Dir.mktmpdir("scimable-identity-")
    @path = File.join(@directory, "identity.sqlite3")
    @db = SQLite3::Database.new(@path)
    @storage = GroupsFixture::SqliteStorage.new(@db)
    @scopes = { "a" => scope("a", "one"), "b" => scope("b", "one"), "a-two" => scope("a", "two") }
    @scopes.each_value do |s|
      %w[shared local].each { |id| @storage.register_user(s, id) }
    end
    @storage.register_user(@scopes.fetch("b"), "foreign")
    @identity = identity_gateway(@storage)
    @groups = group_gateway(@storage)
  end

  def teardown
    @db&.close
    FileUtils.remove_entry(@directory) if @directory
  end

  def scope(tenant, directory)
    Scimable::Scope.new(tenant_key: tenant, directory_key: directory)
  end

  def identity_gateway(storage, authorize: ->(**) { true })
    Scimable::Provisioning.new(resolve_scope: ->(token) { @scopes[token] }, authorize: authorize,
      adapter: GroupsFixture::IdentityLifecycle.new(storage: storage))
  end

  def group_gateway(storage)
    Scimable::Provisioning.new(resolve_scope: ->(token) { @scopes[token] }, authorize: ->(**) { true },
      adapter: GroupsFixture::Store.new(resolve_member: storage.method(:member_exists?), storage: storage))
  end

  def identity(operation, token: "a", id: "shared", **args)
    @identity.call(credential: token, operation: operation, resource_id: id, **args)
  end

  def group(token: "a", members: %w[shared local])
    @groups.call(credential: token, operation: :create, payload: { display_name: "Team", member_ids: members })
  end

  def fetch_group(row, token: "a")
    @groups.call(credential: token, operation: :fetch, resource_id: row.fetch(:id))
  end

  def test_deactivation_and_reactivation_preserve_membership
    row = group
    assert_equal({ id: "shared", active: true }, identity(:fetch))
    2.times do
      assert_equal({ id: "shared", active: false }, identity(:patch, payload: { active: false }))
      assert_equal row, fetch_group(row)
    end
    assert_equal({ id: "shared", active: true }, identity(:patch, payload: { active: true }))
    assert_equal row, fetch_group(row)
  end

  def test_inactive_user_can_still_be_assigned_to_directory_group
    identity(:patch, payload: { active: false })
    row = group(members: ["shared"])
    assert_equal ["shared"], row.fetch(:member_ids)
    assert_equal false, identity(:fetch).fetch(:active)
  end

  def test_lifecycle_does_not_cross_tenant_or_directory
    other = group(token: "b")
    sibling = group(token: "a-two")
    identity(:patch, payload: { active: false })
    %w[b a-two].each { |token| assert_equal true, identity(:fetch, token: token).fetch(:active) }
    assert_raises(GroupsFixture::NotFound) { identity(:remove, id: "foreign") }
    identity(:remove)
    assert_equal other, fetch_group(other, token: "b")
    assert_equal sibling, fetch_group(sibling, token: "a-two")
    %w[b a-two].each { |token| assert_equal true, identity(:fetch, token: token).fetch(:active) }
  end

  def test_delete_removes_only_target_memberships_and_blocks_reuse
    first = group
    second = group(members: ["shared"])
    unrelated = group(members: ["local"])
    assert_equal true, identity(:remove)
    assert_equal ["local"], fetch_group(first).fetch(:member_ids)
    assert_empty fetch_group(second).fetch(:member_ids)
    assert_equal unrelated, fetch_group(unrelated)
    assert_equal true, identity(:fetch, id: "local").fetch(:active)
    assert_raises(GroupsFixture::NotFound) { identity(:fetch) }
    assert_raises(GroupsFixture::NotFound) { identity(:remove) }
    assert_raises(Scimable::InvalidRequest) { group(members: ["shared"]) }
    assert_raises(Scimable::InvalidRequest) { @storage.register_user(@scopes.fetch("a"), "shared") }
  end

  def test_failed_delete_rolls_back_membership_cleanup_and_tombstone
    row = group
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_user_delete BEFORE DELETE ON fixture_users
      WHEN OLD.id = 'shared'
      BEGIN SELECT RAISE(ABORT, 'synthetic late failure'); END;
    SQL
    assert_raises(SQLite3::ConstraintException) { identity(:remove) }
    assert_equal row, fetch_group(row)
    assert_equal true, identity(:fetch).fetch(:active)
    assert_equal 0, @db.get_first_value("SELECT COUNT(*) FROM fixture_retired_users")
    refute @db.transaction_active?
    @db.execute("DROP TRIGGER reject_user_delete")
    assert_equal true, identity(:remove)
  end

  def test_authorization_and_payload_shape_fail_closed
    row = group
    @identity = identity_gateway(@storage, authorize: ->(**) { false })
    assert_raises(Scimable::Forbidden) { identity(:remove) }
    assert_raises(Scimable::Forbidden) { identity(:patch, payload: { active: false }) }
    assert_raises(Scimable::Unauthorized) { identity(:remove, token: "unknown") }
    @identity = identity_gateway(@storage)
    [{}, { active: nil }, { active: "false" }, { active: false, tenant: "b" }, { "active" => false }].each do |payload|
      assert_raises(Scimable::InvalidRequest) { identity(:patch, payload: payload) }
    end
    assert_raises(Scimable::InvalidRequest) { identity(:replace, payload: { active: false }) }
    assert_equal row, fetch_group(row)
    assert_equal true, identity(:fetch).fetch(:active)
  end

  def test_state_and_retirement_survive_reopen
    identity(:patch, payload: { active: false })
    identity(:remove, id: "local")
    @db.close
    @db = SQLite3::Database.new(@path)
    @storage = GroupsFixture::SqliteStorage.new(@db)
    @identity = identity_gateway(@storage)
    assert_equal false, identity(:fetch).fetch(:active)
    assert_raises(GroupsFixture::NotFound) { identity(:fetch, id: "local") }
    assert_raises(Scimable::InvalidRequest) { @storage.register_user(@scopes.fetch("a"), "local") }
  end

  def test_lifecycle_storage_writes_require_transaction_and_boolean
    scope = @scopes.fetch("a")
    row = group
    assert_raises(Scimable::InvalidRequest) { @storage.set_user_active(scope, "shared", false) }
    assert_raises(Scimable::InvalidRequest) { @storage.delete_user(scope, "shared") }
    @storage.transaction do
      assert_raises(Scimable::InvalidRequest) { @storage.set_user_active(scope, "shared", 0) }
    end
    assert_equal true, identity(:fetch).fetch(:active)
    assert_equal row, fetch_group(row)
  end

  def test_competing_group_add_after_delete_must_resolve_again
    row = group(members: [])
    other_db = SQLite3::Database.new(@path)
    other_storage = GroupsFixture::SqliteStorage.new(other_db)
    other_db.busy_timeout = 0
    other_groups = group_gateway(other_storage)
    patch = -> { other_groups.call(credential: "a", operation: :patch, resource_id: row.fetch(:id), payload: { add: ["shared"] }) }
    @storage.transaction do
      @storage.delete_user(@scopes.fetch("a"), "shared")
      assert_raises(SQLite3::BusyException, &patch)
    end
    assert_raises(Scimable::InvalidRequest, &patch)
    assert_empty fetch_group(row).fetch(:member_ids)
  ensure
    other_db&.close
  end
end
