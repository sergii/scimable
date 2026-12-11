# frozen_string_literal: true

require 'openssl'

module Scimable
  module Enterprise
    # Trusted directory configuration, independent of token/request claims.
    class DirectoryProfiles
      def initialize(entries)
        @profiles = {}
        entries.each do |scope, profile|
          raise ArgumentError, 'Invalid directory profile' unless scope.instance_of?(Scope) && AuthenticatedPrincipal::COMPATIBILITY_PROFILES.include?(profile)
          key = [scope.tenant_key, scope.directory_key].freeze
          raise ArgumentError, 'Duplicate directory profile' if @profiles.key?(key)
          @profiles[key] = profile
        end
        @profiles.freeze
        freeze
      end

      def principal(scope:, actor_ref:)
        raise Unauthorized unless scope.instance_of?(Scope)
        profile = @profiles.fetch([scope.tenant_key, scope.directory_key]) { raise Unauthorized }
        AuthenticatedPrincipal.new(scope: scope, actor_ref: actor_ref, compatibility_profile: profile)
      rescue InvalidRequest
        raise Unauthorized
      end
    end

    # Store only keyed token fingerprints. The trusted lookup must read current
    # durable state (not cached positive authentication decisions). Rotation is
    # overlap of two records; revocation or expiry applies independently.
    class OpaqueCredentials
      Record = Data.define(:scope, :actor_ref, :not_before, :expires_at, :revoked_at) do
        def initialize(scope:, actor_ref:, not_before:, expires_at:, revoked_at: nil)
          unless scope.instance_of?(Scope) && actor_ref.is_a?(String) && AuthenticatedPrincipal::ACTOR_REFERENCE.match?(actor_ref) &&
              not_before.instance_of?(Integer) && expires_at.instance_of?(Integer) && not_before < expires_at &&
              (revoked_at.nil? || revoked_at.instance_of?(Integer))
            raise ArgumentError, 'Invalid credential record'
          end
          super(scope: scope, actor_ref: actor_ref.dup.freeze, not_before: not_before, expires_at: expires_at, revoked_at: revoked_at)
        end
      end

      def initialize(key:, lookup:, profiles:, clock: -> { Time.now.to_i })
        unless key.is_a?(String) && key.bytesize >= 32 && lookup.respond_to?(:call) && profiles.instance_of?(DirectoryProfiles) && clock.respond_to?(:call)
          raise ArgumentError, 'Invalid credential configuration'
        end
        @key, @lookup, @profiles, @clock = key.dup.freeze, lookup, profiles, clock
      end

      def inspect = "#<Scimable::Enterprise::OpaqueCredentials [redacted]>"

      def fingerprint(token)
        raise Unauthorized unless token.is_a?(String) && token.ascii_only? && token.bytesize.between?(32, 8192) && Authentication::BEARER_TOKEN.match?(token)
        OpenSSL::HMAC.hexdigest('SHA256', @key, "scimable-opaque-v1\0" + token)
      end

      def call(token)
        record = @lookup.call(fingerprint(token))
        now = @clock.call
        unless record.instance_of?(Record) && now.instance_of?(Integer) && record.not_before <= now && now < record.expires_at && record.revoked_at.nil?
          raise Unauthorized
        end
        @profiles.principal(scope: record.scope, actor_ref: record.actor_ref)
      end
    end
  end
end
