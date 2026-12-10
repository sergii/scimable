# frozen_string_literal: true

require "sqlite3"
require_relative "group_store"
require_relative "audit_trail"
require_relative "transactional_outbox"

module GroupsFixture
  # Disposable relational fixture, not a production schema or database adapter.
  # Each instance owns an independently configured connection; do not share across threads.
  class SqliteStorage
    attr_reader :outbox

    def initialize(db, audit_context: nil, outbox: false, clock: -> { Time.now.to_i })
      raise ArgumentError, "Outbox requires audit context" if outbox && !audit_context
      @db = db
      @db.execute("PRAGMA foreign_keys = ON")
      raise "Foreign key enforcement required" unless @db.get_first_value("PRAGMA foreign_keys") == 1

      @db.busy_timeout = 1_000
      @db.execute_batch(<<~SQL)
        CREATE TABLE IF NOT EXISTS fixture_users (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, id TEXT NOT NULL,
          active INTEGER NOT NULL DEFAULT 1 CHECK (active IN (0, 1)),
          PRIMARY KEY (tenant, directory, id)
        );
        CREATE TABLE IF NOT EXISTS fixture_retired_users (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, id TEXT NOT NULL,
          PRIMARY KEY (tenant, directory, id)
        );
        CREATE TABLE IF NOT EXISTS fixture_groups (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, id TEXT NOT NULL,
          display_name TEXT NOT NULL,
          PRIMARY KEY (tenant, directory, id)
        );
        CREATE TABLE IF NOT EXISTS fixture_group_members (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, group_id TEXT NOT NULL,
          member_id TEXT NOT NULL, position INTEGER NOT NULL,
          PRIMARY KEY (tenant, directory, group_id, member_id),
          UNIQUE (tenant, directory, group_id, position),
          FOREIGN KEY (tenant, directory, group_id)
            REFERENCES fixture_groups (tenant, directory, id) ON DELETE CASCADE,
          FOREIGN KEY (tenant, directory, member_id)
            REFERENCES fixture_users (tenant, directory, id) ON DELETE RESTRICT
        );
        CREATE INDEX IF NOT EXISTS fixture_members_by_user
          ON fixture_group_members (tenant, directory, member_id);
      SQL
      @outbox = TransactionalOutbox.new(@db, clock: clock) if outbox
      @audit = AuditTrail.new(@db, audit_context, outbox: @outbox) if audit_context
    end

    def audit_enabled?
      !@audit.nil?
    end

    def audit_events(scope)
      raise AuditUnavailable, "Audit not configured" unless @audit
      @audit.events(scope)
    end

    def record_audit_failure(scope, type, operation, error)
      raise AuditUnavailable, "Audit not configured" unless @audit
      transaction { @audit.failure(scope, type, operation, error) }
    end

    # Serialize writers before taking the membership snapshot. No nested transactions.
    def transaction
      result = nil
      @db.transaction(:immediate) { result = yield }
      result
    end

    def register_user(scope, id)
      transaction do
        if @db.get_first_value("SELECT 1 FROM fixture_retired_users WHERE tenant = ? AND directory = ? AND id = ?",
          keys(scope) + [id]) == 1
          raise Scimable::InvalidRequest, "Retired user identifier cannot be reused"
        end
        @db.execute("INSERT INTO fixture_users (tenant, directory, id) VALUES (?, ?, ?)", keys(scope) + [id])
      end
    end

    def member_exists?(scope:, member_id:)
      @db.get_first_value("SELECT 1 FROM fixture_users WHERE tenant = ? AND directory = ? AND id = ?",
        keys(scope) + [member_id]) == 1
    end

    def fetch_user(scope, id)
      row = @db.get_first_row("SELECT id, active FROM fixture_users WHERE tenant = ? AND directory = ? AND id = ?",
        keys(scope) + [id])
      raise NotFound, "User not found" unless row

      { id: row.first.freeze, active: row.last == 1 }.freeze
    end

    def set_user_active(scope, id, active)
      require_transaction!
      unless active.equal?(true) || active.equal?(false)
        raise Scimable::InvalidRequest, "Active must be boolean"
      end

      before = fetch_user(scope, id) if @audit
      @db.execute("UPDATE fixture_users SET active = ? WHERE tenant = ? AND directory = ? AND id = ?",
        [active ? 1 : 0] + keys(scope) + [id])
      raise NotFound, "User not found" unless @db.changes == 1

      after = fetch_user(scope, id)
      @audit&.user_change(scope, :patch, before, after)
      after
    end

    def delete_user(scope, id)
      require_transaction!
      before = fetch_user(scope, id)
      @db.execute("INSERT INTO fixture_retired_users (tenant, directory, id) VALUES (?, ?, ?)", keys(scope) + [id])
      @db.execute("DELETE FROM fixture_group_members WHERE tenant = ? AND directory = ? AND member_id = ?", keys(scope) + [id])
      removed_memberships = @db.changes
      @db.execute("DELETE FROM fixture_users WHERE tenant = ? AND directory = ? AND id = ?", keys(scope) + [id])
      raise NotFound, "User not found" unless @db.changes == 1

      @audit&.user_change(scope, :remove, before, nil, memberships_removed: removed_memberships)
      true
    end

    def list(scope)
      @db.execute("SELECT id, display_name FROM fixture_groups WHERE tenant = ? AND directory = ? ORDER BY id", keys(scope))
        .map { |id, name| snapshot(scope, id, name) }.freeze
    end

    def fetch(scope, id)
      row = @db.get_first_row("SELECT id, display_name FROM fixture_groups WHERE tenant = ? AND directory = ? AND id = ?",
        keys(scope) + [id])
      raise NotFound, "Group not found" unless row

      snapshot(scope, *row)
    end

    def insert(scope, row)
      require_transaction!
      @db.execute("INSERT INTO fixture_groups (tenant, directory, id, display_name) VALUES (?, ?, ?, ?)",
        keys(scope) + [row.fetch(:id), row.fetch(:display_name)])
      write_members(scope, row)
      @audit&.group_change(scope, :create, nil, row)
      row
    end

    def replace(scope, row, operation: :replace)
      require_transaction!
      before = fetch(scope, row.fetch(:id)) if @audit
      @db.execute("UPDATE fixture_groups SET display_name = ? WHERE tenant = ? AND directory = ? AND id = ?",
        [row.fetch(:display_name)] + keys(scope) + [row.fetch(:id)])
      raise NotFound, "Group not found" unless @db.changes == 1

      @db.execute("DELETE FROM fixture_group_members WHERE tenant = ? AND directory = ? AND group_id = ?",
        keys(scope) + [row.fetch(:id)])
      write_members(scope, row)
      @audit&.group_change(scope, operation, before, row)
      row
    end

    def delete(scope, id)
      require_transaction!
      before = fetch(scope, id) if @audit
      @db.execute("DELETE FROM fixture_groups WHERE tenant = ? AND directory = ? AND id = ?", keys(scope) + [id])
      raise NotFound, "Group not found" unless @db.changes == 1

      @audit&.group_change(scope, :remove, before, nil)
      true
    end

    private

    def require_transaction!
      raise Scimable::InvalidRequest, "Storage transaction required" unless @db.transaction_active?
    end

    def keys(scope)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)

      [scope.tenant_key, scope.directory_key]
    end

    def write_members(scope, row)
      row.fetch(:member_ids).each_with_index do |id, position|
        @db.execute("INSERT INTO fixture_group_members (tenant, directory, group_id, member_id, position) VALUES (?, ?, ?, ?, ?)",
          keys(scope) + [row.fetch(:id), id, position])
      end
    end

    def snapshot(scope, id, name)
      ids = @db.execute("SELECT member_id FROM fixture_group_members WHERE tenant = ? AND directory = ? AND group_id = ? ORDER BY position",
        keys(scope) + [id]).map { |member| member.first.freeze }.freeze
      { id: id.freeze, display_name: name.freeze, member_ids: ids }.freeze
    end
  end
end
