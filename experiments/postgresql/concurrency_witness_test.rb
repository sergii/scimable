# frozen_string_literal: true

require "minitest/autorun"
require "timeout"
require_relative "adapter"

class PostgreSQLConcurrencyWitnessTest < Minitest::Test
  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @admin.exec("INSERT INTO scim_lab.users VALUES ('a','one','alice','Alice','alice',true), ('a','one','bob','Bob','bob',true), ('a','one','carol','Carol','carol',true)")
    @admin.exec("INSERT INTO scim_lab.groups VALUES ('a','one','team','Team','team')")
    @admin.exec("INSERT INTO scim_lab.memberships VALUES ('a','one','team','alice')")
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @connections = []
  end

  def teardown
    @connections&.each { |db| db.close unless db.finished? }
    @admin&.close
  end

  def connect
    db = PG.connect(ENV.fetch("SCIM_LAB_APP_URL"))
    @connections << db
    db.exec("SET statement_timeout = '10s'")
    db
  end

  def begin_unlocked(db)
    db.exec("BEGIN ISOLATION LEVEL READ COMMITTED")
    db.exec("SELECT set_config('scim_lab.tenant','a',true), set_config('scim_lab.directory','one',true)")
  end

  def members(db)
    db.exec("SELECT user_id FROM scim_lab.memberships WHERE tenant='a' AND directory='one' AND group_id='team' ORDER BY user_id").map { |row| row.fetch("user_id") }
  end

  def replace_members(db, ids)
    db.exec("DELETE FROM scim_lab.memberships WHERE tenant='a' AND directory='one' AND group_id='team'")
    ids.each do |id|
      db.exec_params("INSERT INTO scim_lab.memberships VALUES ('a','one','team',$1)", [id])
    end
  end

  def test_stale_write_negative_control_replays_exact_schedule
    bob, carol = connect, connect
    refute_equal bob.backend_pid, carol.backend_pid
    begin_unlocked(bob)
    begin_unlocked(carol)
    old_bob, old_carol = members(bob), members(carol)
    assert_equal ["alice"], old_bob
    assert_equal old_bob, old_carol
    replace_members(bob, old_bob + ["bob"])
    bob.exec("COMMIT")
    replace_members(carol, old_carol + ["carol"])
    carol.exec("COMMIT")
    assert_equal %w[alice carol], members(@admin)
    refute_equal %w[alice bob carol], members(@admin)
  end

  def test_reference_transaction_serializes_competing_additive_patches
    opened, release = Queue.new, Queue.new
    unit = PostgresReferenceTransaction.new(connection_factory: -> {
      db = connect
      opened << db.backend_pid
      db
    })
    adapter = PostgresReferenceAdapter.new(transaction: unit, kind: :groups)
    patch = ->(id) { adapter.call(scope: @scope, operation: :patch, resource_id: "team", payload: { add: [id] }, query: nil) }
    first = Thread.new do
      unit.call(scope: @scope, resource_type: :group, operation: :patch, resource_id: "team") do
        result = patch.call("bob")
        release.pop
        result
      end
    end
    first_pid = Timeout.timeout(10) { opened.pop }
    second = Thread.new { patch.call("carol") }
    second_pid = Timeout.timeout(10) { opened.pop }
    refute_equal first_pid, second_pid
    Timeout.timeout(10) do
      loop do
        blocked = @admin.exec_params("SELECT $1::integer = ANY(pg_blocking_pids($2::integer)) AS blocked", [first_pid, second_pid]).first.fetch("blocked")
        break if blocked == "t"
        sleep 0.01
      end
    end
    assert_equal ["alice"], members(@admin)
    release << true
    assert_equal %w[alice bob], Timeout.timeout(10) { first.value }.fetch(:member_ids).sort
    assert_equal %w[alice bob carol], Timeout.timeout(10) { second.value }.fetch(:member_ids).sort
    assert_equal %w[alice bob carol], members(@admin)
  ensure
    release << true if release
    [first, second].compact.each { |thread| thread.join(12) || thread.kill.join }
  end
end
