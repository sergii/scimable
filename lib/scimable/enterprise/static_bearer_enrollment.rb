# frozen_string_literal: true

require "securerandom"
require_relative "credentials"

module Scimable
  module Enterprise
    # Experimental host-owned enrollment seam. Persistence callbacks must bind
    # an existing client to scope and atomically persist/revoke and audit.
    # Only fingerprints reach storage; current verification remains OpaqueCredentials.
    class StaticBearerEnrollment
      IDENTIFIER = AuthenticatedPrincipal::ACTOR_REFERENCE
      MAX_LIFETIME = 90 * 86_400

      class Issued
        attr_reader :credential_id, :expires_at

        def initialize(credential_id:, token:, expires_at:)
          @credential_id, @token, @expires_at = credential_id.freeze, token, expires_at
          @lock = Mutex.new
        end

        # A lost response cannot be recovered; revoke the orphan and issue again.
        def take_token!
          @lock.synchronize do
            token = @token
            raise InvalidRequest, "Credential secret no longer available" unless token
            @token = nil
            token
          end
        end

        def inspect = "#<Scimable::Enterprise::StaticBearerEnrollment::Issued [redacted]>"
        alias to_s inspect
        def as_json(*) = raise(InvalidRequest, "Credential secret is not serializable")
        def to_json(*) = raise(InvalidRequest, "Credential secret is not serializable")
        def marshal_dump = raise(InvalidRequest, "Credential secret is not serializable")
        def initialize_copy(*) = raise(InvalidRequest, "Credential secret is not copyable")
      end

      def initialize(verifier:, authorize:, persist:, revoke:, clock: -> { Time.now.to_i }, max_lifetime: MAX_LIFETIME)
        unless verifier.instance_of?(OpaqueCredentials) &&
            [authorize, persist, revoke, clock].all? { |v| v.respond_to?(:call) } &&
            max_lifetime.instance_of?(Integer) && max_lifetime.between?(1, MAX_LIFETIME)
          raise ArgumentError, "Invalid credential enrollment configuration"
        end
        @verifier, @authorize, @persist, @revoke, @clock, @max_lifetime =
          verifier, authorize, persist, revoke, clock, max_lifetime
      end

      def issue(scope:, client_id:, actor_ref:, operator_ref:, expires_at:)
        validate!(scope, client_id, operator_ref, actor_ref)
        now = time!
        unless expires_at.instance_of?(Integer) && (expires_at - now).between?(1, @max_lifetime)
          raise InvalidRequest, "Invalid credential lifetime"
        end
        permit!(:create, scope, client_id, operator_ref, nil, actor_ref, expires_at)
        credential_id = SecureRandom.hex(16)
        token = SecureRandom.urlsafe_base64(32, false)
        record = OpaqueCredentials::Record.new(scope: scope, actor_ref: actor_ref, not_before: now, expires_at: expires_at)
        unless @persist.call(scope: scope, client_id: client_id, credential_id: credential_id,
            purpose: :static_bearer, fingerprint: @verifier.fingerprint(token), record: record,
            operator_ref: operator_ref).equal?(true)
          raise Conflict, "Credential enrollment rejected"
        end
        Issued.new(credential_id: credential_id, token: token, expires_at: expires_at)
      end

      def revoke(scope:, client_id:, credential_id:, operator_ref:)
        validate!(scope, client_id, operator_ref, credential_id)
        raise InvalidRequest, "Invalid credential identifier" unless /\A[0-9a-f]{32}\z/.match?(credential_id)
        now = time!
        permit!(:revoke, scope, client_id, operator_ref, credential_id, nil, nil)
        unless @revoke.call(scope: scope, client_id: client_id, credential_id: credential_id,
            purpose: :static_bearer, revoked_at: now, operator_ref: operator_ref).equal?(true)
          raise NotFound, "Credential not found"
        end
        true
      end

      private

      def validate!(scope, *identifiers)
        unless scope.instance_of?(Scope) && identifiers.all? { |value| value.is_a?(String) && value.ascii_only? && IDENTIFIER.match?(value) }
          raise InvalidRequest, "Invalid credential enrollment request"
        end
      end

      def time!
        now = @clock.call
        raise InvalidRequest, "Invalid credential clock" unless now.instance_of?(Integer) && now >= 0
        now
      end

      def permit!(operation, scope, client_id, operator_ref, credential_id, actor_ref, expires_at)
        unless @authorize.call(operation: operation, scope: scope, client_id: client_id,
            operator_ref: operator_ref, credential_id: credential_id, actor_ref: actor_ref, expires_at: expires_at).equal?(true)
          raise Forbidden, "Credential administration denied"
        end
      end
    end
  end
end
