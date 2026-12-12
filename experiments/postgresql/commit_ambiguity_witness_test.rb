# frozen_string_literal: true

require "minitest/autorun"
require "pg"
require "timeout"
require_relative "transaction"

# Disposable host fixture, not a SCIM extension or production retry policy.
class PostgreSQLCommitAmbiguityWitnessTest < Minitest::Test
  class PayloadConflict < StandardError; end
  class InjectedRollback < StandardError; end

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec(<<~SQL)
      CREATE TABLE IF NOT EXISTS scim_lab.f11_effects (
        tenant text NOT NULL, directory text NOT NULL, amount integer NOT NULL,
        PRIMARY KEY (tenant, directory)
      );
      CREATE TABLE IF NOT EXISTS scim_lab.f11_receipts (
        tenant text NOT NULL, directory text NOT NULL, command_key text NOT NULL,
        payload text NOT NULL, result integer NOT NULL,
        PRIMARY KEY (tenant, directory, command_key)
      );
      ALTER TABLE scim_lab.f11_effects ENABLE ROW LEVEL SECURITY;
      ALTER TABLE scim_lab.f11_effects FORCE ROW LEVEL SECURITY;
      ALTER TABLE scim_lab.f11_receipts ENABLE ROW LEVEL SECURITY;
      ALTER TABLE scim_lab.f11_receipts FORCE ROW LEVEL SECURITY;
      DROP POLICY IF EXISTS scope ON scim_lab.f11_effects;
      DROP POLICY IF EXISTS scope ON scim_lab.f11_receipts;
      CREATE POLICY scope ON scim_lab.f11_effects USING (
        tenant = current_setting('scim_lab.tenant', true) AND directory = current_setting('scim_lab.directory', true)
      );
      CREATE POLICY scope ON scim_lab.f11_receipts USING (
        tenant = current_setting('scim_lab.tenant', true) AND directory = current_setting('scim_lab.directory', true)
      );
      GRANT SELECT, INSERT, UPDATE ON scim_lab.f11_effects, scim_lab.f11_receipts TO scim_app;
      TRUNCATE scim_lab.f11_effects, scim_lab.f11_receipts;
    SQL
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @unit = PostgresReferenceTransaction.new(connection_factory: -> {
      db = PG.connect(ENV.fetch("SCIM_LAB_APP_URL"))
      db.exec("SET statement_timeout = '10s'")
      db
    })
  end

  def teardown
    @admin&.close
  end

  def increment(db, keys)
    db.exec_params(<<~SQL, keys).first.fetch("amount").to_i
      INSERT INTO scim_lab.f11_effects (tenant,directory,amount) VALUES ($1,$2,1)
      ON CONFLICT (tenant,directory) DO UPDATE SET amount = f11_effects.amount + 1
      RETURNING amount
    SQL
  end

  def execute(key: "request-1", payload: "add-bob", scope: @scope, deduplicate: true, fault: nil)
    @unit.call(scope: scope, resource_type: :group, operation: :patch, resource_id: "team") do
      @unit.with_connection(scope: scope, read_only: false) do |db, keys|
        receipt = deduplicate && db.exec_params(
          "SELECT payload,result FROM scim_lab.f11_receipts WHERE tenant=$1 AND directory=$2 AND command_key=$3",
          keys + [key]).first
        if receipt
          raise PayloadConflict unless receipt.fetch("payload") == payload
          receipt.fetch("result").to_i
        else
          value = increment(db, keys)
          raise InjectedRollback if fault == :after_effect
          if deduplicate
            db.exec_params("INSERT INTO scim_lab.f11_receipts VALUES ($1,$2,$3,$4,$5)", keys + [key, payload, value])
          end
          raise InjectedRollback if fault == :after_receipt
          if fault == :disconnect_before_commit
            db.close
            raise InjectedRollback, "Connection closed before COMMIT"
          end
          value
        end
      end
    end
  end

  def amount(scope = @scope)
    @admin.exec_params("SELECT amount FROM scim_lab.f11_effects WHERE tenant=$1 AND directory=$2",
      [scope.tenant_key, scope.directory_key]).first&.fetch("amount").to_i
  end

  def receipts
    @admin.exec("SELECT count(*) FROM scim_lab.f11_receipts").first.fetch("count").to_i
  end

  def test_committed_response_discarded_then_retried
    execute # Intentionally discard the committed response.
    assert_equal 1, execute
    assert_equal 1, amount
    assert_equal 1, receipts
  end

  def test_rollback_between_effect_and_receipt_and_after_receipt
    [:after_effect, :after_receipt].each do |fault|
      assert_raises(InjectedRollback) { execute(fault: fault) }
      assert_equal 0, amount
      assert_equal 0, receipts
    end
    assert_equal 1, execute
    assert_equal 1, receipts
  end

  def test_connection_closed_before_commit_then_retried
    assert_raises(InjectedRollback) { execute(fault: :disconnect_before_commit) }
    assert_equal 0, amount
    assert_equal 0, receipts
    assert_equal 1, execute
    assert_equal 1, amount
  end

  def test_payload_conflict_and_scope_isolation
    assert_equal 1, execute
    assert_raises(PayloadConflict) { execute(payload: "add-carol") }
    assert_equal 1, amount
    assert_equal 1, receipts
    other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    foreign = Scimable::Scope.new(tenant_key: "b", directory_key: "one")
    [other, foreign].each do |scope|
      assert_equal 1, execute(scope: scope, payload: "add-carol")
      assert_equal 1, amount(scope)
    end
    assert_equal 1, amount
    assert_equal 3, receipts
  end

  def test_duplicate_delivery_negative_control
    execute(deduplicate: false)
    assert_equal 2, execute(deduplicate: false)
    assert_equal 2, amount
    assert_equal 0, receipts
  end

  def test_concurrent_same_key
    ready, go = Queue.new, Queue.new
    threads = 2.times.map do
      Thread.new { ready << true; go.pop; execute }
    end
    Timeout.timeout(15) do
      2.times { ready.pop }
      2.times { go << true }
      assert_equal [1, 1], threads.map(&:value)
    end
    assert_equal 1, amount
    assert_equal 1, receipts
  ensure
    threads&.each { |thread| thread.join(12) || thread.kill.join }
  end
end
