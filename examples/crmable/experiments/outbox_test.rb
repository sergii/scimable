# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "fileutils"
require_relative "sqlite_group_storage"
require_relative "identity_lifecycle"
require_relative "transactional_outbox"

class TransactionalOutboxTest < Minitest::Test
  def setup
    @dir = Dir.mktmpdir
    @path = File.join(@dir, "outbox.sqlite3")
    @db = SQLite3::Database.new(@path)
    @now = 1000
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    @context = GroupsFixture::AuditContext.new(actor_id: SecureRandom.uuid, correlation_id: SecureRandom.uuid, hmac_key: "test-key-" * 5)
    @storage = GroupsFixture::SqliteStorage.new(@db, audit_context: @context, outbox: true, clock: -> { @now })
    @queue = @storage.outbox
    @store = GroupsFixture::Store.new(resolve_member: @storage.method(:member_exists?), storage: @storage)
  end

  def teardown
    @db&.close
    FileUtils.remove_entry(@dir) if @dir
  end

  def create(scope = @scope)
    @store.call(scope: scope, operation: :create, resource_id: nil, payload: { display_name: "private name" }, query: nil)
  end

  def claim(scope = @scope)
    @queue.claim(scope, lease_seconds: 10)
  end

  def test_atomic_enqueue_and_safe_envelope
    row = create
    audit = @storage.audit_events(@scope).first
    event = claim
    assert_equal audit.fetch(:event_id), event.fetch(:event_id)
    assert_equal "group.create", event.fetch(:kind)
    assert_equal audit.fetch(:resource_ref), event.fetch(:resource_ref)
    assert_equal 1, event.fetch(:attempt)
    refute_includes JSON.generate(event), row.fetch(:id)
    refute_includes JSON.generate(event), "private name"
    assert @queue.ack(@scope, event.fetch(:event_id), event.fetch(:lease_token))
    assert_nil claim
  end

  def test_outbox_insert_failure_rolls_back_business_and_audit
    @db.execute_batch("CREATE TRIGGER reject_outbox BEFORE INSERT ON fixture_outbox BEGIN SELECT RAISE(ABORT, 'synthetic'); END;")
    assert_raises(SQLite3::ConstraintException) { create }
    assert_empty @storage.list(@scope)
    assert_empty @storage.audit_events(@scope)
    assert_nil claim
  end

  def test_rollback_after_enqueue_leaves_no_delivery
    assert_raises(RuntimeError) do
      @storage.transaction do
        @storage.insert(@scope, { id: "group", display_name: "name", member_ids: [] })
        raise "rollback"
      end
    end
    assert_nil claim
    assert_empty @storage.audit_events(@scope)
  end

  def test_scope_isolation_and_stale_token_rejection
    create
    create(@other)
    event = claim
    other = claim(@other)
    refute_equal event[:event_id], other[:event_id]
    refute @queue.ack(@other, event[:event_id], event[:lease_token])
    refute @queue.ack(@scope, event[:event_id], "wrong")
    assert_nil claim
    @now += 10
    renewed = claim
    assert_equal event[:event_id], renewed[:event_id]
    refute_equal event[:lease_token], renewed[:lease_token]
    refute @queue.ack(@scope, event[:event_id], event[:lease_token])
    assert @queue.ack(@scope, renewed[:event_id], renewed[:lease_token])
  end

  def test_retry_backoff_and_dead_letter
    create
    event = claim
    assert @queue.retry_later(@scope, event[:event_id], event[:lease_token])
    assert_nil claim
    @now += 5
    event = claim
    assert_equal 2, event[:attempt]
    assert @queue.retry_later(@scope, event[:event_id], event[:lease_token])
    @now += 9
    assert_nil claim
    @now += 1
    event = claim
    assert_equal 3, event[:attempt]
    assert @queue.retry_later(@scope, event[:event_id], event[:lease_token])
    @now += 100
    assert_nil claim
    assert_equal "dead", @db.get_first_value("SELECT state FROM fixture_outbox")
  end

  def test_crashed_worker_exhausts_attempts
    create
    event = nil
    3.times do |i|
      event = claim
      assert_equal i + 1, event[:attempt]
      @now += 10
    end
    assert_nil claim
    assert_equal "dead", @db.get_first_value("SELECT state FROM fixture_outbox")
    refute @queue.ack(@scope, event[:event_id], event[:lease_token])
  end

  def test_expired_lease_cannot_ack_or_retry_even_before_reclaim
    create
    event = claim
    @now += 10
    refute @queue.ack(@scope, event[:event_id], event[:lease_token])
    refute @queue.retry_later(@scope, event[:event_id], event[:lease_token])
    assert_equal event[:event_id], claim[:event_id]
  end

  def test_reopen_and_second_connection_cannot_double_claim
    create
    db2 = SQLite3::Database.new(@path)
    begin
      queue2 = GroupsFixture::TransactionalOutbox.new(db2, clock: -> { @now })
      event = claim
      assert_nil queue2.claim(@scope, lease_seconds: 10)
      @now += 10
      renewed = queue2.claim(@scope, lease_seconds: 10)
      assert_equal event[:event_id], renewed[:event_id]
      assert_equal 2, renewed[:attempt]
    ensure
      db2.close
    end
  end

  def test_identity_mutations_emit_but_noop_and_failed_calls_do_not
    @storage.register_user(@scope, "private-user")
    lifecycle = GroupsFixture::IdentityLifecycle.new(storage: @storage)
    2.times { lifecycle.call(scope: @scope, operation: :patch, resource_id: "private-user", payload: { active: false }, query: nil) }
    assert_raises(GroupsFixture::NotFound) { lifecycle.call(scope: @scope, operation: :remove, resource_id: "missing", payload: nil, query: nil) }
    lifecycle.call(scope: @scope, operation: :remove, resource_id: "private-user", payload: nil, query: nil)
    assert_equal 3, @storage.audit_events(@scope).size
    first = claim
    assert_equal "user.patch", first[:kind]
    @queue.ack(@scope, first[:event_id], first[:lease_token])
    assert_equal "user.remove", claim[:kind]
  end

  def test_group_noop_and_audited_denial_do_not_enqueue
    row = create
    first = claim
    assert @queue.ack(@scope, first[:event_id], first[:lease_token])
    @store.call(scope: @scope, operation: :patch, resource_id: row[:id],
      payload: { display_name: row[:display_name] }, query: nil)
    gateway = GroupsFixture::AuditedGateway.new(storage: @storage, resource_type: :group,
      resolve_scope: ->(_) { @scope }, authorize: ->(**) { false }, adapter: @store)
    assert_raises(Scimable::Forbidden) do
      gateway.call(credential: "fixture-token", operation: :remove, resource_id: row[:id])
    end
    assert_equal %w[success success denied], @storage.audit_events(@scope).map { |e| e[:outcome] }
    assert_nil claim
  end

  def test_scope_and_transaction_guards
    assert_raises(ArgumentError) { GroupsFixture::SqliteStorage.new(@db, outbox: true) }
    assert_raises(Scimable::InvalidRequest) do
      @queue.enqueue(@scope, event_id: SecureRandom.uuid, kind: "group.create", resource_ref: "a" * 64)
    end
    assert_raises(Scimable::InvalidScope) { @queue.claim(nil) }
    assert_raises(ArgumentError) { @queue.claim(@scope, lease_seconds: 0) }
    assert_nil claim
  end

  def test_inbox_receipts_are_scoped
    inbox = GroupsFixture::DeliveryInbox.new(@db)
    id = SecureRandom.uuid
    assert inbox.consume(@scope, id) { }
    assert inbox.consume(@other, id) { }
    refute inbox.consume(@scope, id) { flunk "duplicate effect" }
  end

  def test_inbox_deduplicates_and_rolls_back_local_effect
    create
    event = claim
    inbox = GroupsFixture::DeliveryInbox.new(@db)
    @db.execute("CREATE TABLE effects (value TEXT)")
    assert_raises(RuntimeError) do
      inbox.consume(@scope, event[:event_id]) do
        @db.execute("INSERT INTO effects VALUES ('effect')")
        raise "rollback"
      end
    end
    assert_equal 0, @db.get_first_value("SELECT COUNT(*) FROM effects")
    assert inbox.consume(@scope, event[:event_id]) { @db.execute("INSERT INTO effects VALUES ('effect')") }
    @now += 10
    duplicate = claim
    refute inbox.consume(@scope, duplicate[:event_id]) { flunk "duplicate effect" }
    assert_equal 1, @db.get_first_value("SELECT COUNT(*) FROM effects")
    assert @queue.ack(@scope, duplicate[:event_id], duplicate[:lease_token])
  end
end
