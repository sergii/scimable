# frozen_string_literal: true

require "pg"
require "scimable"

# Reference-only transaction owner. The factory must return a fresh connection.
# The active connection is fiber-local and never shared between requests.
class PostgresReferenceTransaction
  def initialize(connection_factory:)
    @connect = connection_factory
    @slot = :"scim_lab_transaction_#{object_id}"
  end

  def call(scope:, resource_type:, operation:, resource_id:, &work)
    raise Scimable::InvalidRequest if Thread.current[@slot] || !%i[create replace patch remove].include?(operation)
    transaction(scope, read_only: false) { work.call }
  end

  def with_connection(scope:, read_only:, &work)
    keys = scope_keys(scope)
    active = Thread.current[@slot]
    if active
      raise Scimable::InvalidScope unless active.fetch(:keys) == keys
      raise Scimable::InvalidRequest if active.fetch(:read_only) && !read_only
      return work.call(active.fetch(:db), keys)
    end
    transaction(scope, read_only: read_only, &work)
  end

  # Generic HTTP PATCH must participate in the endpoint-owned transaction.
  # Never open and commit a second independent transaction here.
  def with_active_write_connection(scope:)
    keys = scope_keys(scope)
    active = Thread.current[@slot]
    raise Scimable::InvalidRequest unless active && !active.fetch(:read_only)
    raise Scimable::InvalidScope unless active.fetch(:keys) == keys
    yield(active.fetch(:db), keys)
  end

  private

  def scope_keys(scope)
    raise Scimable::InvalidScope unless scope.instance_of?(Scimable::Scope)
    [scope.tenant_key, scope.directory_key].freeze
  end

  def transaction(scope, read_only:)
    keys = scope_keys(scope)
    db = @connect.call
    raise Scimable::InvalidRequest unless db.transaction_status == PG::PQTRANS_IDLE
    db.exec(read_only ? "BEGIN ISOLATION LEVEL REPEATABLE READ READ ONLY" : "BEGIN")
    db.exec_params("SELECT set_config('scim_lab.tenant', $1, true), set_config('scim_lab.directory', $2, true)", keys)
    unless read_only
      db.exec_params("SELECT pg_advisory_xact_lock(hashtextextended(jsonb_build_array($1::text, $2::text)::text, 0))", keys)
    end
    Thread.current[@slot] = { db: db, keys: keys, read_only: read_only }.freeze
    result = yield(db, keys)
    raise IOError, "Transaction did not commit" unless db.exec("COMMIT").cmd_status == "COMMIT"
    result
  rescue PG::UniqueViolation
    raise Scimable::Conflict, "Scoped resource conflict"
  rescue PG::ForeignKeyViolation, PG::CharacterNotInRepertoire
    raise Scimable::InvalidRequest, "Invalid scoped resource"
  ensure
    Thread.current[@slot] = nil
    if db && !db.finished?
      begin
        db.exec("ROLLBACK") unless db.transaction_status == PG::PQTRANS_IDLE
      ensure
        db.close
      end
    end
  end
end
