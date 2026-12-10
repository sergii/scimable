# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require "json"
require_relative "sqlite_group_storage"
require_relative "identity_lifecycle"
require_relative "audit_trail"

class AuditTrailTest < Minitest::Test
  parallelize_me!
  ACTOR = "11111111-1111-4111-8111-111111111111"
  REQUEST = "22222222-2222-4222-8222-222222222222"
  KEY = "synthetic-hmac-key-for-test-only-123456789"

  def setup
    @dir = Dir.mktmpdir("scimable-audit-")
    @path = File.join(@dir, "audit.sqlite3")
    @db = SQLite3::Database.new(@path)
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    @foreign = Scimable::Scope.new(tenant_key: "b", directory_key: "one")
    @context = GroupsFixture::AuditContext.new(actor_id: ACTOR, correlation_id: REQUEST, hmac_key: KEY)
    @storage = GroupsFixture::SqliteStorage.new(@db, audit_context: @context)
    [@scope, @other, @foreign].each { |s| @storage.register_user(s, "private-user@example.test") }
  end

  def teardown
    @db&.close
    FileUtils.remove_entry(@dir) if @dir
  end

  def gateway(type = :group, authorize: ->(**) { true })
    adapter = if type == :group
      GroupsFixture::Store.new(resolve_member: @storage.method(:member_exists?), storage: @storage)
    else
      GroupsFixture::IdentityLifecycle.new(storage: @storage)
    end
    GroupsFixture::AuditedGateway.new(storage: @storage, resource_type: type,
      resolve_scope: ->(credential) { { "secret-token" => @scope, "other-token" => @other, "foreign-token" => @foreign }[credential] },
      authorize: authorize, adapter: adapter)
  end

  def create(token: "secret-token")
    gateway.call(credential: token, operation: :create,
      payload: { display_name: "private-team-name", member_ids: ["private-user@example.test"] })
  end

  def events(scope = @scope)
    @storage.audit_events(scope)
  end

  def test_group_mutations_record_safe_changes_and_correlation
    row = create
    id = row.fetch(:id)
    gateway.call(credential: "secret-token", operation: :patch, resource_id: id,
      payload: { display_name: "new-secret-name", remove: ["private-user@example.test"] })
    gateway.call(credential: "secret-token", operation: :replace, resource_id: id,
      payload: { display_name: "replacement-secret", member_ids: [] })
    gateway.call(credential: "secret-token", operation: :remove, resource_id: id)
    log = events
    assert_equal %w[create patch replace remove], log.map { |e| e.fetch(:operation) }
    assert_equal 4, log.map { |e| e.fetch(:event_id) }.uniq.size
    refute log.any? { |e| e.key?(:sequence) }
    assert_equal ["success"], log.map { |e| e.fetch(:outcome) }.uniq
    assert_equal [ACTOR], log.map { |e| e.fetch(:actor_id) }.uniq
    assert_equal [REQUEST], log.map { |e| e.fetch(:correlation_id) }.uniq
    assert_equal 1, log.map { |e| e.fetch(:resource_ref) }.uniq.size
    assert_match(/\A[0-9a-f]{64}\z/, log.first.fetch(:resource_ref))
    assert_equal({ "before" => { "member_count" => 1 }, "after" => { "member_count" => 0 },
      "changes" => { "display_name_changed" => true, "members_added" => 0, "members_removed" => 1 } }, log[1].fetch(:details))
    text = JSON.generate(log)
    ["secret-token", "private-user@example.test", "private-team-name", "new-secret-name", "replacement-secret", id, KEY].each do |secret|
      refute_includes text, secret
    end
  end

  def test_identity_changes_and_cleanup_share_audit_transaction
    create
    g = gateway(:user)
    g.call(credential: "secret-token", operation: :patch, resource_id: "private-user@example.test", payload: { active: false })
    g.call(credential: "secret-token", operation: :remove, resource_id: "private-user@example.test")
    log = events.select { |e| e.fetch(:resource_type) == "user" }
    assert_equal %w[patch remove], log.map { |e| e.fetch(:operation) }
    assert_equal({ "before" => { "active" => true }, "after" => { "active" => false }, "changes" => {} }, log.first.fetch(:details))
    assert_equal 1, log.last.fetch(:details).fetch("changes").fetch("memberships_removed")
    assert_equal log.first.fetch(:resource_ref), log.last.fetch(:resource_ref)
    refute_includes JSON.generate(log), "private-user@example.test"
    assert_equal 0, @db.get_first_value("SELECT COUNT(*) FROM fixture_group_members")
  end

  def test_scope_isolation_and_domain_separation
    create
    create(token: "other-token")
    create(token: "foreign-token")
    assert_equal 1, events.size
    assert_equal 1, events(@other).size
    assert_equal 1, events(@foreign).size
    ["secret-token", "other-token", "foreign-token"].each do |token|
      gateway(:user).call(credential: token, operation: :patch, resource_id: "private-user@example.test", payload: { active: false })
    end
    assert_equal 3, [@scope, @other, @foreign].map { |s| events(s).last.fetch(:resource_ref) }.uniq.size
  end

  def test_denials_and_invalid_requests_are_safe_and_do_not_mutate
    row = create
    assert_raises(Scimable::Forbidden) do
      gateway(authorize: ->(**) { false }).call(credential: "secret-token", operation: :remove, resource_id: row.fetch(:id))
    end
    assert_raises(Scimable::InvalidRequest) do
      gateway.call(credential: "secret-token", operation: :patch, resource_id: row.fetch(:id), payload: { add: ["private-invalid-user"] })
    end
    assert_raises(GroupsFixture::NotFound) do
      gateway.call(credential: "secret-token", operation: :remove, resource_id: "private-missing-id")
    end
    assert_raises(Scimable::Unauthorized) do
      gateway.call(credential: "unknown-secret-token", operation: :remove, resource_id: row.fetch(:id))
    end
    assert_equal row, @storage.fetch(@scope, row.fetch(:id))
    assert_equal %w[success denied rejected rejected], events.map { |e| e.fetch(:outcome) }
    assert_equal [nil, "forbidden", "invalid_request", "not_found"], events.map { |e| e.fetch(:reason) }
    assert events.drop(1).all? { |e| e.fetch(:resource_ref).nil? && e.fetch(:details).empty? }
    refute_includes JSON.generate(events), "private-invalid-user"
    assert_empty events(@other)
    assert_empty events(@foreign)
  end

  def test_audit_insert_failure_rolls_back_business_mutation
    row = create
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_success_audit BEFORE INSERT ON fixture_audit_events
      WHEN NEW.outcome = 'success' BEGIN SELECT RAISE(ABORT, 'synthetic audit failure'); END;
    SQL
    assert_raises(SQLite3::ConstraintException) do
      gateway.call(credential: "secret-token", operation: :patch, resource_id: row.fetch(:id), payload: { member_ids: [] })
    end
    assert_equal row, @storage.fetch(@scope, row.fetch(:id))
    assert_equal %w[success failed], events.map { |e| e.fetch(:outcome) }
    assert_equal "storage_error", events.last.fetch(:reason)
    refute @db.transaction_active?
  end

  def test_business_failure_does_not_leave_success_event
    row = create
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_delete BEFORE DELETE ON fixture_users
      BEGIN SELECT RAISE(ABORT, 'private database message'); END;
    SQL
    assert_raises(SQLite3::ConstraintException) do
      gateway(:user).call(credential: "secret-token", operation: :remove, resource_id: "private-user@example.test")
    end
    assert_equal row, @storage.fetch(@scope, row.fetch(:id))
    assert_equal %w[success failed], events.map { |e| e.fetch(:outcome) }
    refute_includes JSON.generate(events), "private database message"
  end

  def test_failed_failure_audit_is_explicit
    row = create
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_all_audit BEFORE INSERT ON fixture_audit_events
      BEGIN SELECT RAISE(ABORT, 'no audit sink'); END;
    SQL
    assert_raises(GroupsFixture::AuditUnavailable) do
      gateway(authorize: ->(**) { false }).call(credential: "secret-token", operation: :remove, resource_id: row.fetch(:id))
    end
    assert_equal row, @storage.fetch(@scope, row.fetch(:id))
    assert_equal 1, events.size
    refute @db.transaction_active?
  end

  def test_read_operations_do_not_create_events_and_journal_survives_reopen
    row = create
    gateway.call(credential: "secret-token", operation: :list)
    gateway.call(credential: "secret-token", operation: :fetch, resource_id: row.fetch(:id))
    expected = events
    @db.close
    @db = SQLite3::Database.new(@path)
    @storage = GroupsFixture::SqliteStorage.new(@db, audit_context: @context)
    assert_equal 1, expected.size
    assert_equal expected, events
  end

  def test_rollback_after_success_event_insert_removes_both_records
    row = { id: "synthetic-group", display_name: "Transient", member_ids: [] }
    assert_raises(RuntimeError) do
      @storage.transaction do
        @storage.insert(@scope, row)
        assert_equal 1, events.size
        raise "synthetic rollback"
      end
    end
    assert_empty events
    assert_raises(GroupsFixture::NotFound) { @storage.fetch(@scope, row.fetch(:id)) }
  end

  def test_audit_failure_rolls_back_identity_retirement_and_membership_cleanup
    row = create
    @db.execute_batch(<<~SQL)
      CREATE TRIGGER reject_user_success BEFORE INSERT ON fixture_audit_events
      WHEN NEW.resource_type = 'user' AND NEW.outcome = 'success'
      BEGIN SELECT RAISE(ABORT, 'synthetic audit failure'); END;
    SQL
    assert_raises(SQLite3::ConstraintException) do
      gateway(:user).call(credential: "secret-token", operation: :remove, resource_id: "private-user@example.test")
    end
    assert_equal row, @storage.fetch(@scope, row.fetch(:id))
    assert_equal true, @storage.fetch_user(@scope, "private-user@example.test").fetch(:active)
    assert_equal 0, @db.get_first_value("SELECT COUNT(*) FROM fixture_retired_users")
    assert_equal %w[success failed], events.map { |e| e.fetch(:outcome) }
  end

  def test_context_requires_trusted_opaque_ids_and_key
    assert_raises(ArgumentError) { GroupsFixture::AuditContext.new(actor_id: "a@example.test", correlation_id: REQUEST, hmac_key: KEY) }
    assert_raises(ArgumentError) { GroupsFixture::AuditContext.new(actor_id: ACTOR, correlation_id: "payload", hmac_key: KEY) }
    assert_raises(ArgumentError) { GroupsFixture::AuditContext.new(actor_id: ACTOR, correlation_id: REQUEST, hmac_key: "short") }
  end
end
