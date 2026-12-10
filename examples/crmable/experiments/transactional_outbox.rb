# frozen_string_literal: true

require "sqlite3"
require "securerandom"
require_relative "group_store"

module GroupsFixture
  # Internal notification queue. A claim is a lease, not a delivery guarantee.
  class TransactionalOutbox
    MAX_ATTEMPTS = 3
    KINDS = %w[group.create group.replace group.patch group.remove user.patch user.remove].freeze

    def initialize(db, clock: -> { Time.now.to_i })
      @db, @clock = db, clock
      @db.execute_batch(<<~SQL)
        CREATE TABLE IF NOT EXISTS fixture_outbox (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, event_id TEXT NOT NULL,
          kind TEXT NOT NULL, resource_ref TEXT NOT NULL,
          state TEXT NOT NULL DEFAULT 'pending' CHECK (state IN ('pending','leased','delivered','dead')),
          attempts INTEGER NOT NULL DEFAULT 0, available_at INTEGER NOT NULL,
          lease_until INTEGER, lease_token TEXT,
          PRIMARY KEY (tenant, directory, event_id)
        );
        CREATE INDEX IF NOT EXISTS fixture_outbox_ready
          ON fixture_outbox (tenant, directory, state, available_at, lease_until);
      SQL
    end

    def enqueue(scope, event_id:, kind:, resource_ref:)
      raise Scimable::InvalidRequest, "Outbox transaction required" unless @db.transaction_active?
      unless KINDS.include?(kind) && resource_ref.is_a?(String) && /\A[0-9a-f]{64}\z/.match?(resource_ref)
        raise ArgumentError, "Invalid notification envelope"
      end
      @db.execute(<<~SQL, keys(scope) + [event_id, kind, resource_ref, now])
        INSERT INTO fixture_outbox (tenant, directory, event_id, kind, resource_ref, available_at)
        VALUES (?, ?, ?, ?, ?, ?)
      SQL
    end

    def claim(scope, lease_seconds: 30)
      unless lease_seconds.is_a?(Integer) && lease_seconds.between?(1, 300)
        raise ArgumentError, "Invalid lease duration"
      end
      result = nil
      @db.transaction(:immediate) do
        time = now
        scoped = keys(scope)
        @db.execute(<<~SQL, scoped + [MAX_ATTEMPTS, time])
          UPDATE fixture_outbox SET state = 'dead', lease_token = NULL, lease_until = NULL
          WHERE tenant = ? AND directory = ? AND state = 'leased' AND attempts >= ? AND lease_until <= ?
        SQL
        row = @db.get_first_row(<<~SQL, scoped + [MAX_ATTEMPTS, time, time])
          SELECT event_id, kind, resource_ref, attempts FROM fixture_outbox
          WHERE tenant = ? AND directory = ? AND attempts < ? AND
            ((state = 'pending' AND available_at <= ?) OR (state = 'leased' AND lease_until <= ?))
          ORDER BY available_at, rowid LIMIT 1
        SQL
        if row
          id, kind, ref, attempts = row
          token = SecureRandom.uuid
          @db.execute(<<~SQL, [token, time + lease_seconds] + scoped + [id])
            UPDATE fixture_outbox SET state = 'leased', attempts = attempts + 1,
              lease_token = ?, lease_until = ? WHERE tenant = ? AND directory = ? AND event_id = ?
          SQL
          result = { event_id: id, kind: kind, resource_ref: ref, attempt: attempts + 1, lease_token: token }.transform_values(&:freeze).freeze
        end
      end
      result
    end

    def ack(scope, event_id, lease_token)
      finish(scope, event_id, lease_token, retrying: false)
    end

    def retry_later(scope, event_id, lease_token)
      finish(scope, event_id, lease_token, retrying: true)
    end

    private

    def finish(scope, id, token, retrying:)
      result = false
      @db.transaction(:immediate) do
        time = now
        selector = keys(scope) + [id, token, time]
        attempts = @db.get_first_value(<<~SQL, selector)
          SELECT attempts FROM fixture_outbox WHERE tenant = ? AND directory = ? AND event_id = ?
            AND state = 'leased' AND lease_token = ? AND lease_until > ?
        SQL
        if attempts
          state = retrying ? (attempts >= MAX_ATTEMPTS ? "dead" : "pending") : "delivered"
          available = state == "pending" ? time + 5 * 2**(attempts - 1) : time
          @db.execute(<<~SQL, [state, available] + selector)
            UPDATE fixture_outbox SET state = ?, available_at = ?, lease_token = NULL, lease_until = NULL
            WHERE tenant = ? AND directory = ? AND event_id = ? AND state = 'leased' AND lease_token = ? AND lease_until > ?
          SQL
          result = @db.changes == 1
        end
      end
      result
    end

    def now
      value = @clock.call
      raise ArgumentError, "Integer clock required" unless value.is_a?(Integer)
      value
    end

    def keys(scope)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)
      [scope.tenant_key, scope.directory_key]
    end
  end

  # Demonstrates idempotence for effects written to this same database transaction.
  # External side effects require their own idempotency contract.
  class DeliveryInbox
    def initialize(db)
      @db = db
      @db.execute_batch(<<~SQL)
        CREATE TABLE IF NOT EXISTS fixture_delivery_receipts (
          tenant TEXT NOT NULL, directory TEXT NOT NULL, event_id TEXT NOT NULL,
          PRIMARY KEY (tenant, directory, event_id)
        );
      SQL
    end

    def consume(scope, event_id)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)
      raise ArgumentError, "Invalid event ID" unless event_id.is_a?(String) && !event_id.empty?
      applied = false
      @db.transaction(:immediate) do
        @db.execute(<<~SQL, [scope.tenant_key, scope.directory_key, event_id])
          INSERT INTO fixture_delivery_receipts (tenant, directory, event_id) VALUES (?, ?, ?)
          ON CONFLICT (tenant, directory, event_id) DO NOTHING
        SQL
        if @db.changes == 1
          yield
          applied = true
        end
      end
      applied
    end
  end
end
