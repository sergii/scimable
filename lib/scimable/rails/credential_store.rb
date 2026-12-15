# frozen_string_literal: true

require "active_record"
require "scimable/enterprise"

module Scimable
  module RailsIntegration
    # Opt-in reference repository for the dedicated, generated credential tables.
    # Host owns operator authorization, client creation/disable and key custody.
    # Always read current primary state; never cache positive authentication.
    class CredentialStore
      SC = %w[tenant_key directory_key].freeze
      CLIENT = (SC + ["client_id"]).freeze
      CREDENTIAL = (CLIENT + ["credential_id"]).freeze

      attr_reader :verifier, :enrollment

      def initialize(directory:, client:, credential:, event:, key:, key_version:, profiles:, authorize:, clock: -> { Time.now.to_i })
        @directory, @client, @credential, @event = directory, client, credential, event
        @models = [directory, client, credential, event]
        unless @models.all? { |m| m.is_a?(Class) && m < ::ActiveRecord::Base } &&
            @models.map(&:table_name) == %w[scim_directories scim_provisioning_clients scim_client_credentials scim_credential_events] &&
            key_version.is_a?(String) && AuthenticatedPrincipal::ACTOR_REFERENCE.match?(key_version)
          raise ArgumentError, "Invalid credential repository configuration"
        end
        @pool = directory.connection_pool
        @key_version = key_version.dup.freeze
        @profiles, @authorize, @clock = profiles, authorize, clock
        @verifier = Enterprise::OpaqueCredentials.new(key: key, profiles: profiles, lookup: method(:lookup), clock: clock)
        @enrollment = Enterprise::StaticBearerEnrollment.new(verifier: @verifier, authorize: authorize,
          persist: method(:persist), revoke: method(:revoke), rotate: method(:rotate), clock: clock)
        verify!
      end

      def inspect = "#<Scimable::RailsIntegration::CredentialStore [redacted]>"

      def verify!
        primary!
        @pool.with_connection do |db|
          raise ArgumentError, "Unsupported credential database" unless %w[PostgreSQL SQLite].include?(db.adapter_name)
          raise ArgumentError, "SQLite foreign keys disabled" if db.adapter_name == "SQLite" && db.select_value("PRAGMA foreign_keys").to_i != 1
          { @directory => SC, @client => CLIENT + %w[actor_ref], @credential => CREDENTIAL + %w[purpose key_version fingerprint not_before expires_at],
            @event => CREDENTIAL + %w[event_id operation operator_ref occurred_at] }.each do |m, columns|
            raise ArgumentError, "Missing required credential columns" unless columns.all? { |c| m.columns_hash[c] && !m.columns_hash[c].null }
          end
          { @client => %w[disabled_at], @credential => %w[revoked_at] }.each do |m, columns|
            raise ArgumentError, "Missing nullable lifecycle column" unless columns.all? { |c| m.columns_hash[c]&.null }
          end
          [[@directory, SC], [@client, CLIENT], [@client, ["client_id"]], [@credential, CREDENTIAL],
            [@credential, ["credential_id"]], [@credential, %w[key_version fingerprint]], [@event, ["event_id"]]].each do |m, columns|
            raise ArgumentError, "Missing unique credential index" unless db.indexes(m.table_name).any? { |i| i.unique && i.where.nil? && i.columns == columns }
          end
          [[@client, @directory, SC], [@credential, @client, CLIENT], [@event, @credential, CREDENTIAL]].each do |m, parent, columns|
            unless db.foreign_keys(m.table_name).any? { |fk| fk.to_table == parent.table_name && Array(fk.column) == columns &&
                Array(fk.primary_key) == columns && [nil, :restrict, :no_action].include?(fk.on_delete) && [nil, :restrict, :no_action].include?(fk.on_update) }
              raise ArgumentError, "Missing restrictive scoped credential foreign key"
            end
          end
        end
        true
      end

      # Metadata only, scoped to an existing client. Cursor is a public ID,
      # never a fingerprint. Limit bounds operator output and database work.
      def list(scope:, client_id:, operator_ref:, after: nil, limit: 100)
        ids = [client_id, operator_ref]
        unless scope.instance_of?(Scope) && ids.all? { |id| id.is_a?(String) && id.ascii_only? && AuthenticatedPrincipal::ACTOR_REFERENCE.match?(id) } &&
            (after.nil? || (after.is_a?(String) && /\A[0-9a-f]{32}\z/.match?(after))) &&
            limit.instance_of?(Integer) && limit.between?(1, 100)
          raise InvalidRequest, "Invalid credential list request"
        end
        unless @authorize.call(operation: :list, scope: scope, client_id: client_id, operator_ref: operator_ref,
            credential_id: nil, actor_ref: nil, expires_at: nil).equal?(true)
          raise Forbidden, "Credential administration denied"
        end
        result = write(scope, client_id) do |client, binding|
          relation = @credential.unscoped.where(binding.merge(purpose: "static_bearer"))
          relation = relation.where(@credential.arel_table[:credential_id].gt(after)) if after
          now = @clock.call
          raise InvalidRequest, "Invalid credential clock" unless now.instance_of?(Integer) && now >= 0
          rows = relation.order(:credential_id).limit(limit + 1).pluck(:credential_id, :key_version, :not_before, :expires_at, :revoked_at)
          items = rows.first(limit).map do |id, version, starts, ends, revoked|
            state = if revoked then "revoked"
                    elsif client.disabled_at then "client_disabled"
                    elsif version != @key_version then "key_unavailable"
                    elsif now >= ends then "expired"
                    elsif now < starts then "pending"
                    else "active"
                    end
            { credential_id: id, key_version: version, not_before: starts, expires_at: ends, revoked_at: revoked, status: state }
          end
          { credentials: items, next_after: rows.size > limit ? items.last.fetch(:credential_id) : nil }
        end
        raise NotFound, "Client not found" unless result
        result
      end

      private

      def primary!
        unless ::ActiveRecord::Base.current_role == ::ActiveRecord.writing_role &&
            @models.all? { |m| m.connection_pool.equal?(@pool) }
          raise Forbidden, "Credential repository requires the configured primary connection"
        end
      end

      def keys(scope)
        raise InvalidScope unless scope.instance_of?(Scope)
        { tenant_key: scope.tenant_key, directory_key: scope.directory_key }
      end

      def lookup(fingerprint)
        primary!
        @pool.with_connection do |db|
          raise Forbidden, "Credential verification requires current durable state" if db.transaction_open?
          @credential.uncached do
            # One current-state query binds the secret to its enabled client.
            row = @credential.unscoped.joins("INNER JOIN scim_provisioning_clients ON scim_provisioning_clients.tenant_key = scim_client_credentials.tenant_key AND scim_provisioning_clients.directory_key = scim_client_credentials.directory_key AND scim_provisioning_clients.client_id = scim_client_credentials.client_id")
              .where(scim_client_credentials: { key_version: @key_version, fingerprint: fingerprint, purpose: "static_bearer" },
                scim_provisioning_clients: { disabled_at: nil })
              .select("scim_client_credentials.*", "scim_provisioning_clients.actor_ref AS bound_actor_ref").first
            if row
              Enterprise::OpaqueCredentials::Record.new(scope: Scope.new(tenant_key: row.tenant_key, directory_key: row.directory_key),
                actor_ref: row.bound_actor_ref, not_before: row.not_before, expires_at: row.expires_at, revoked_at: row.revoked_at)
            end
          end
        end
      end

      def write(scope, client_id)
        primary!
        @pool.with_connection do |db|
          raise Forbidden, "Credential write requires outermost transaction" if db.transaction_open?
          completed = false
          result = @directory.uncached do
            db.transaction do
              @directory.unscoped.where(keys(scope)).lock(true).sole
              binding = @client.unscoped.where(keys(scope).merge(client_id: client_id)).lock(true).sole
              value = yield(binding, keys(scope).merge(client_id: client_id))
              completed = true
              value
            end
          end
          raise Conflict, "Credential transaction rolled back" unless completed
          result
        end
      rescue ::ActiveRecord::RecordNotFound
        false
      rescue ::ActiveRecord::RecordNotUnique, ::ActiveRecord::InvalidForeignKey, ::ActiveRecord::RecordInvalid
        raise Conflict, "Credential persistence rejected"
      end

      def persist(scope:, client_id:, credential_id:, purpose:, fingerprint:, record:, operator_ref:)
        return false unless purpose == :static_bearer && record.scope.equal?(scope)
        # Do not enroll an unusable credential for an unconfigured directory.
        begin
          @profiles.principal(scope: scope, actor_ref: record.actor_ref)
        rescue Unauthorized
          return false
        end
        write(scope, client_id) do |client, binding|
          next false unless client.disabled_at.nil? && client.actor_ref == record.actor_ref
          insert_credential!(binding, credential_id, purpose, fingerprint, record, operator_ref)
          true
        end
      end

      def insert_credential!(binding, credential_id, purpose, fingerprint, record, operator_ref)
        row = @credential.unscoped.create!(binding.merge(credential_id: credential_id, purpose: purpose.to_s,
          key_version: @key_version, fingerprint: fingerprint, not_before: record.not_before, expires_at: record.expires_at))
        raise Conflict, "Credential persistence rejected" unless row.persisted?
        audit!(binding, credential_id, "create", operator_ref, record.not_before)
      end

      def rotate(scope:, client_id:, credential_id:, replacement_id:, purpose:, fingerprint:, record:, operator_ref:, grace_until:)
        return false unless purpose == :static_bearer && record.scope.equal?(scope)
        begin
          @profiles.principal(scope: scope, actor_ref: record.actor_ref)
        rescue Unauthorized
          return false
        end
        write(scope, client_id) do |client, binding|
          next false unless client.disabled_at.nil? && client.actor_ref == record.actor_ref
          old = @credential.unscoped.where(binding.merge(credential_id: credential_id, purpose: purpose.to_s, key_version: @key_version)).lock(true).sole
          now = @clock.call
          next false unless now.instance_of?(Integer) && record.not_before <= now &&
            old.revoked_at.nil? && old.not_before <= now && now < old.expires_at && now < grace_until && now < record.expires_at
          next false if @event.unscoped.exists?(binding.merge(credential_id: credential_id, operation: "rotate"))
          # Never extend the predecessor; grace starts when the operator asks,
          # and a repeated rotation of the same predecessor is rejected.
          unless old.update!(expires_at: [old.expires_at, grace_until].min).equal?(true)
            raise Conflict, "Credential rotation rejected"
          end
          insert_credential!(binding, replacement_id, purpose, fingerprint, record, operator_ref)
          audit!(binding, credential_id, "rotate", operator_ref, now)
          true
        end
      end

      def revoke(scope:, client_id:, credential_id:, purpose:, revoked_at:, operator_ref:)
        return false unless purpose == :static_bearer
        write(scope, client_id) do |_, binding|
          row = @credential.unscoped.where(binding.merge(credential_id: credential_id, purpose: purpose.to_s)).lock(true).sole
          if row.revoked_at.nil?
            raise Conflict, "Credential revocation rejected" unless row.update!(revoked_at: revoked_at).equal?(true)
            audit!(binding, credential_id, "revoke", operator_ref, revoked_at)
          end
          true
        end
      end

      def audit!(binding, credential_id, operation, operator_ref, at)
        row = @event.unscoped.create!(binding.merge(credential_id: credential_id, event_id: SecureRandom.uuid,
          operation: operation, operator_ref: operator_ref, occurred_at: at))
        raise Conflict, "Credential audit rejected" unless row.persisted?
      end
    end
  end
end
