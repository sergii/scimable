# frozen_string_literal: true

require 'json'
require 'openssl'

module Scimable
  module Enterprise
    # Deliberately bounded RFC 9068 RS256 profile. The host fetches, validates,
    # refreshes and expires issuer-specific JWKS outside the request path.
    # No untrusted URL/key discovery, token issuance or vendor-specific claims.
    class JwtAccess
      MAX_TOKEN = 8192
      KEY_ID = /\A[A-Za-z0-9_.:-]{1,128}\z/
      Binding = Data.define(:scope, :actor_ref)

      class Jwks
        def initialize(document, valid_until:)
          unless document.is_a?(Hash) && document['keys'].is_a?(Array) && document['keys'].size.between?(1, 32) && valid_until.instance_of?(Integer)
            raise ArgumentError, 'Invalid JWKS snapshot'
          end
          @valid_until = valid_until
          @keys = {}
          document['keys'].each do |key|
            unless key.is_a?(Hash) && key['kid'].is_a?(String) && KEY_ID.match?(key['kid']) && !@keys.key?(key['kid']) &&
                key['kty'] == 'RSA' && [nil, 'RS256'].include?(key['alg']) && [nil, 'sig'].include?(key['use']) &&
                [nil, ['verify']].include?(key['key_ops']) && (key.keys & %w[d p q dp dq qi oth]).empty?
              raise ArgumentError, 'Unsupported or duplicate JWK'
            end
            n = OpenSSL::BN.new(JwtAccess.decode64(key['n'], 1024), 2)
            e = OpenSSL::BN.new(JwtAccess.decode64(key['e'], 8), 2)
            raise ArgumentError, 'Invalid RSA key' unless n.num_bits.between?(2048, 4096) && n.odd? && e.to_i == 65_537
            der = OpenSSL::ASN1::Sequence([OpenSSL::ASN1::Integer(n), OpenSSL::ASN1::Integer(e)]).to_der
            @keys[key['kid'].dup.freeze] = OpenSSL::PKey::RSA.new(der)
          end
          @keys.freeze
          freeze
        rescue Unauthorized, OpenSSL::OpenSSLError, TypeError
          raise ArgumentError, 'Invalid JWK'
        end

        def key(kid, now)
          raise Unauthorized unless now < @valid_until
          @keys.fetch(kid) { raise Unauthorized }
        end
      end

      def self.decode64(value, max)
        unless value.is_a?(String) && value.ascii_only? && value.bytesize.between?(1, max) && /\A[A-Za-z0-9_-]+\z/.match?(value)
          raise Unauthorized
        end
        raw = (value.tr("-_", "+/") + "=" * ((4 - value.length % 4) % 4)).unpack1("m0")
        raise Unauthorized unless [raw].pack("m0").tr("+/", "-_").delete_suffix("=").delete_suffix("=") == value
        raw
      rescue ArgumentError
        raise Unauthorized
      end

      def initialize(issuer:, audience:, jwks:, bind:, profiles:, clock: -> { Time.now.to_i }, max_lifetime: 3600)
        unless [issuer, audience].all? { |v| v.is_a?(String) && !v.empty? && v.bytesize <= 1024 } &&
            [jwks, bind, clock].all? { |v| v.respond_to?(:call) } && profiles.instance_of?(DirectoryProfiles) && max_lifetime.instance_of?(Integer) && max_lifetime.between?(1, 86_400)
          raise ArgumentError, 'Invalid JWT verifier configuration'
        end
        @issuer, @audience = issuer.dup.freeze, audience.dup.freeze
        @jwks, @bind, @profiles, @clock, @max_lifetime = jwks, bind, profiles, clock, max_lifetime
      end

      def call(token)
        raise Unauthorized unless token.is_a?(String) && token.ascii_only? && token.bytesize <= MAX_TOKEN
        parts = token.split('.', -1)
        raise Unauthorized unless parts.size == 3
        header = object(parts[0], 2048)
        unless (header.keys - %w[alg typ kid]).empty? && header['alg'] == 'RS256' && %w[at+jwt application/at+jwt].include?(header['typ']) && header['kid'].is_a?(String) && KEY_ID.match?(header['kid'])
          raise Unauthorized
        end
        now = @clock.call
        raise Unauthorized unless now.instance_of?(Integer)
        keys = @jwks.call
        raise Unauthorized unless keys.instance_of?(Jwks)
        signature = self.class.decode64(parts[2], 1024)
        raise Unauthorized unless keys.key(header['kid'], now).verify('SHA256', signature, parts.first(2).join('.'))
        claims = object(parts[1], MAX_TOKEN)
        validate_claims!(claims, now)
        # Client and subject are distinct, verified inputs. The host maps their
        # exact tuple to one directory. No scope/profile is taken from claims.
        binding = @bind.call(issuer: @issuer, client_id: claims['client_id'].freeze, subject: claims['sub'].freeze, token_id: claims['jti'].freeze)
        raise Unauthorized unless binding.instance_of?(Binding)
        @profiles.principal(scope: binding.scope, actor_ref: binding.actor_ref)
      rescue JSON::ParserError, OpenSSL::OpenSSLError
        raise Unauthorized
      end

      private

      def object(segment, max)
        raw = self.class.decode64(segment, max).force_encoding(Encoding::UTF_8)
        raise Unauthorized unless raw.valid_encoding?
        value = JSON.parse(raw, allow_duplicate_key: false, max_nesting: 8)
        raise Unauthorized unless value.is_a?(Hash)
        value
      end

      def validate_claims!(claims, now)
        aud = claims['aud'].is_a?(String) ? [claims['aud']] : claims['aud']
        unless claims['iss'] == @issuer && aud.is_a?(Array) && aud.size.between?(1, 16) && aud.all? { |v| v.is_a?(String) } && aud.include?(@audience) &&
            %w[sub client_id jti].all? { |name| claims[name].is_a?(String) && claims[name].valid_encoding? && claims[name].bytesize.between?(1, 256) } &&
            %w[exp iat].all? { |name| claims[name].instance_of?(Integer) } && claims['iat'] <= now && now < claims['exp'] &&
            (claims['exp'] - claims['iat']).between?(1, @max_lifetime) &&
            (!claims.key?('nbf') || (claims['nbf'].instance_of?(Integer) && claims['nbf'] <= now))
          raise Unauthorized
        end
      end
    end
  end
end
