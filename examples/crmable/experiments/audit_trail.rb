# frozen_string_literal: true

require "json"
require "openssl"
require "time"
require "securerandom"
require "sqlite3"
require_relative "group_store"

module GroupsFixture
  class AuditUnavailable < Scimable::Error; end

  # Construct from trusted host metadata, not from SCIM payloads or headers.
  class AuditContext
    UUID = /\A[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\z/i
    attr_reader :actor_id, :correlation_id

    def initialize(actor_id:, correlation_id:, hmac_key:)
      unless [actor_id, correlation_id].all? { |id| id.is_a?(String) && id.ascii_only? && UUID.match?(id) } &&
          hmac_key.is_a?(String) && hmac_key.bytesize >= 32
        raise ArgumentError, "Trusted audit context required"
      end
      @actor_id = actor_id.dup.freeze
      @correlation_id = correlation_id.dup.freeze
      @hmac_key = hmac_key.dup.freeze
      freeze
    end

    def resource_ref(scope, resource_type, id)
      OpenSSL::HMAC.hexdigest("SHA256", @hmac_key,
        JSON.generate(["scimable-audit-v1", scope.tenant_key, scope.directory_key, resource_type, id]))
    end
  end

  # Fixture-only journal; opaque resource references are pseudonymous, not anonymous.
  class AuditTrail
    TYPES = %i[group user].freeze
    MUTATIONS = %i[create replace patch remove].freeze

    def initialize(db, context, outbox: nil)
      raise ArgumentError, "Audit context required" unless context.instance_of?(AuditContext)
      @db = db
      @context = context
      @outbox = outbox
      @db.execute_batch(<<~SQL)
        CREATE TABLE IF NOT EXISTS fixture_audit_events (
          sequence INTEGER PRIMARY KEY AUTOINCREMENT,
          event_id TEXT NOT NULL UNIQUE,
          tenant TEXT NOT NULL, directory TEXT NOT NULL,
          actor_id TEXT NOT NULL, correlation_id TEXT NOT NULL,
          resource_type TEXT NOT NULL CHECK (resource_type IN ('group','user')),
          operation TEXT NOT NULL CHECK (operation IN ('create','replace','patch','remove','fetch','list','unknown')),
          outcome TEXT NOT NULL CHECK (outcome IN ('success','denied','rejected','failed')),
          resource_ref TEXT, reason TEXT, details TEXT NOT NULL, occurred_at TEXT NOT NULL
        );
        CREATE INDEX IF NOT EXISTS fixture_audit_scope_sequence
          ON fixture_audit_events (tenant, directory, sequence);
      SQL
    end

    def group_change(scope, operation, before, after)
      old_members = before&.fetch(:member_ids) || []
      new_members = after&.fetch(:member_ids) || []
      details = { before: before && { member_count: old_members.size },
        after: after && { member_count: new_members.size },
        changes: { display_name_changed: !!(before && after && before.fetch(:display_name) != after.fetch(:display_name)),
          members_added: (new_members - old_members).size, members_removed: (old_members - new_members).size } }
      success(scope, :group, operation, (after || before).fetch(:id), details, changed: before != after)
    end

    def user_change(scope, operation, before, after, memberships_removed: nil)
      changes = memberships_removed.nil? ? {} : { memberships_removed: memberships_removed }
      success(scope, :user, operation, (after || before).fetch(:id),
        { before: before && { active: before.fetch(:active) }, after: after && { active: after.fetch(:active) }, changes: changes }, changed: before != after)
    end

    def failure(scope, resource_type, operation, error)
      outcome, reason = case error
      when Scimable::Forbidden then %w[denied forbidden]
      when Scimable::InvalidRequest then %w[rejected invalid_request]
      when GroupsFixture::NotFound then %w[rejected not_found]
      when SQLite3::Exception then %w[failed storage_error]
      else %w[failed internal_error]
      end
      op = Scimable::Provisioning::OPERATIONS.include?(operation) ? operation : :unknown
      append(scope, resource_type, op, outcome, nil, reason, {})
    end

    def events(scope)
      @db.execute(<<~SQL, scope_keys(scope)).map do |row|
        SELECT event_id, actor_id, correlation_id, resource_type, operation, outcome,
          resource_ref, reason, details, occurred_at FROM fixture_audit_events
        WHERE tenant = ? AND directory = ? ORDER BY sequence
      SQL
        event_id, actor, correlation, type, op, outcome, ref, reason, details, time = row
        { event_id: event_id, actor_id: actor, correlation_id: correlation, resource_type: type,
          operation: op, outcome: outcome, resource_ref: ref, reason: reason,
          details: JSON.parse(details), occurred_at: time }
      end
    end

    private

    def success(scope, resource_type, operation, id, details, changed:)
      raise ArgumentError, "Invalid audit operation" unless MUTATIONS.include?(operation)
      ref = @context.resource_ref(scope, resource_type, id)
      event_id = append(scope, resource_type, operation, "success", ref, nil, details)
      @outbox&.enqueue(scope, event_id: event_id, kind: "#{resource_type}.#{operation}", resource_ref: ref) if changed
    end

    def append(scope, type, operation, outcome, ref, reason, details)
      raise Scimable::InvalidRequest, "Audit transaction required" unless @db.transaction_active?
      raise ArgumentError, "Invalid audit resource type" unless TYPES.include?(type)
      event_id = SecureRandom.uuid
      @db.execute(<<~SQL, scope_keys(scope) + [event_id, @context.actor_id, @context.correlation_id, type.to_s, operation.to_s, outcome, ref, reason, JSON.generate(details), Time.now.utc.iso8601(6)])
        INSERT INTO fixture_audit_events (tenant, directory, event_id, actor_id, correlation_id,
          resource_type, operation, outcome, resource_ref, reason, details, occurred_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
      SQL
      event_id
    end

    def scope_keys(scope)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)
      [scope.tenant_key, scope.directory_key]
    end
  end

  # Record scoped rejections only after the adapter transaction has rolled back.
  # Authentication failures without a trusted scope belong to a separate host security log.
  class AuditedGateway
    def initialize(storage:, resource_type:, resolve_scope:, authorize:, adapter:)
      unless storage.audit_enabled? && AuditTrail::TYPES.include?(resource_type)
        raise ArgumentError, "Audited storage and resource type required"
      end
      @storage, @resource_type, @resolve_scope, @authorize, @adapter = storage, resource_type, resolve_scope, authorize, adapter
    end

    def call(credential:, operation:, **arguments)
      scope = nil
      gateway = Scimable::Provisioning.new(resolve_scope: ->(value) {
        resolved = @resolve_scope.call(value)
        scope = resolved if resolved.instance_of?(Scimable::Scope)
        resolved
      }, authorize: @authorize, adapter: @adapter)
      gateway.call(credential: credential, operation: operation, **arguments)
    rescue StandardError => error
      if scope
        begin
          @storage.record_audit_failure(scope, @resource_type, operation, error)
        rescue StandardError
          raise AuditUnavailable, "Audit failure could not be recorded"
        end
      end
      raise
    end
  end
end
