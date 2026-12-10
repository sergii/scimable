# frozen_string_literal: true

require "minitest/autorun"
require "json"
require "scimable/mutation_transaction"
require_relative "transaction"

class PostgreSQLTransactionTest < Minitest::Test
  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @connect = -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) }
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @unit = PostgresReferenceTransaction.new(connection_factory: @connect)
    @transaction = Scimable::MutationTransaction.new(@unit)
  end

  def teardown
    @admin&.close
  end

  def mutate(scope = @scope, &block)
    @transaction.call(scope: scope, resource_type: :user, operation: :create, resource_id: nil, &block)
  end

  def insert(scope = @scope, name: "Alice", id: "one")
    @unit.with_connection(scope: scope, read_only: false) do |db, keys|
      db.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,$3,$4,$5,true)", keys + [id, name, name.downcase])
      db.backend_pid
    end
  end

  def count
    @admin.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count").to_i
  end

  def test_prepared_response_and_writes_share_outer_transaction
    response = mutate do
      first_pid = insert
      @unit.with_connection(scope: @scope, read_only: true) do |db, _|
        assert_equal first_pid, db.backend_pid
        assert_equal 1, db.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count").to_i
      end
      assert_equal 0, count
      [201, {}, [JSON.generate(id: "one")]]
    end
    assert_equal 201, response.first
    assert_equal 1, count
  end

  def test_serialization_failure_rolls_back_real_write
    assert_raises(JSON::GeneratorError) do
      mutate do
        insert
        JSON.generate(Float::NAN)
      end
    end
    assert_equal 0, count
    mutate { insert }
    assert_equal 1, count
  end

  def test_deferred_constraint_failure_at_commit
    @admin.exec(<<~SQL)
      CREATE FUNCTION scim_lab.reject_commit() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'Injected deferred failure'; END $$;
      CREATE CONSTRAINT TRIGGER reject_commit AFTER INSERT ON scim_lab.users
      DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION scim_lab.reject_commit();
    SQL
    prepared = false
    assert_raises(PG::RaiseException) do
      mutate do
        insert
        prepared = true
        [201, {}, [JSON.generate(id: "one")]]
      end
    end
    assert prepared
    assert_equal 0, count
  ensure
    @admin.exec("DROP TRIGGER IF EXISTS reject_commit ON scim_lab.users; DROP FUNCTION IF EXISTS scim_lab.reject_commit()")
  end

  def test_cross_scope_reuse_rejected_and_rolled_back
    [Scimable::Scope.new(tenant_key: "b", directory_key: "one"), Scimable::Scope.new(tenant_key: "a", directory_key: "two")].each do |other|
      assert_raises(Scimable::InvalidScope) do
        mutate do
          insert
          insert(other, id: "foreign")
        end
      end
      assert_equal 0, count
    end
  end

  def test_nested_outer_transaction_is_rejected
    assert_raises(Scimable::InvalidRequest) { mutate { mutate { insert } } }
    assert_equal 0, count
  end

  def test_duplicate_prevention_after_lost_response
    mutate { insert }
    # Simulate a committed response discarded by the caller.
    assert_raises(Scimable::Conflict) { mutate { insert(id: "two", name: "ALICE") } }
    assert_equal 1, count
    other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    mutate(other) { insert(other, id: "two", name: "ALICE") }
    assert_equal 2, count
  end

  def test_aborted_transaction_cannot_report_success
    assert_raises(IOError) do
      mutate do
        insert
        begin
          insert(id: "two", name: "ALICE")
        rescue PG::UniqueViolation
          [201, {}, []]
        end
      end
    end
    assert_equal 0, count
  end
end
