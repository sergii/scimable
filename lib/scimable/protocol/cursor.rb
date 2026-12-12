# frozen_string_literal: true

require 'openssl'
require 'json'
require_relative 'wire_error'

module Scimable
  module Protocol
    # Stateless, encrypted and authenticated keyset position. No snapshot promise.
    class Cursor
      ID = /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/
      attr_reader :ttl

      def initialize(key:, ttl: 300, clock: -> { Time.now.to_i })
        unless key.is_a?(String) && key.bytesize == 32 && ttl.instance_of?(Integer) && ttl.between?(1, 3600) && clock.respond_to?(:call)
          raise ArgumentError, 'Invalid cursor configuration'
        end
        @key, @ttl, @clock = key.dup.freeze, ttl, clock
      end

      def inspect = '#<Scimable::Protocol::Cursor [redacted]>'

      def issue(context:, after:)
        raise ArgumentError unless after.is_a?(String) && ID.match?(after)
        cipher = OpenSSL::Cipher.new('aes-256-gcm').encrypt
        cipher.key = @key
        nonce = cipher.random_iv
        cipher.auth_data = aad(context)
        text = cipher.update(JSON.generate([1, @clock.call + @ttl, after])) + cipher.final
        [nonce + cipher.auth_tag + text].pack('m0').tr('+/', '-_').delete_suffix('=').delete_suffix('=')
      end

      def read(token, context:)
        invalid! unless token.is_a?(String) && token.ascii_only? && token.bytesize.between?(40, 1024) && /\A[A-Za-z0-9_-]+\z/.match?(token)
        raw = (token.tr('-_', '+/') + '=' * ((4 - token.length % 4) % 4)).unpack1('m0')
        invalid! unless [raw].pack('m0').tr('+/', '-_').delete_suffix('=').delete_suffix('=') == token
        cipher = OpenSSL::Cipher.new('aes-256-gcm').decrypt
        cipher.key = @key
        cipher.iv = raw.byteslice(0, 12)
        cipher.auth_tag = raw.byteslice(12, 16)
        cipher.auth_data = aad(context)
        values = JSON.parse(cipher.update(raw.byteslice(28..)) + cipher.final, max_nesting: 2)
        invalid! unless values.is_a?(Array) && values.size == 3 && values[0] == 1 && values[1].instance_of?(Integer) && values[2].is_a?(String) && ID.match?(values[2])
        raise WireError.new('Cursor expired', scim_type: 'expiredCursor') unless @clock.call < values[1]
        values[2].freeze
      rescue OpenSSL::Cipher::CipherError, JSON::ParserError, ArgumentError, TypeError
        invalid!
      end

      private

      def aad(context)
        JSON.generate(['scimable-cursor-v1', context])
      end

      def invalid!
        raise WireError.new('Invalid cursor', scim_type: 'invalidCursor')
      end
    end
  end
end
