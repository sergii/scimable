# frozen_string_literal: true

require_relative 'diagnostics'
require_relative 'mutation_transaction'
require 'openssl'
require 'securerandom'
require 'base64'

module Scimable
  module Diagnostics
    # Enroll original requests before execution. A replay never dispatches a
    # mutation. The host owns one actual transaction for ledger and resource.
    class ProductionReplay
      MAX_RECEIPT = 256 * 1024
      KEY = /\A[A-Za-z0-9_-]{16,128}\z/
      PATH = /\A\/(Users|Groups)(?:\/([A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}))?\z/
      HEADERS = %w[content-type cache-control location etag].freeze
      Result = Data.define(:state, :status, :response) do
        def inspect = "#<Replay result #{state} #{status}>"
      end
      Request = Data.define(:method, :path, :body, :if_match) do
        def inspect = '#<Replay request [redacted]>'
      end
      Entry = Data.define(:fingerprint, :receipt)
      class Rejected < StandardError
        attr_reader :response
        def initialize(response)
          @response = response
          super('Mutation rejected')
        end
      end

      def initialize(authentication:, routes:, unit_of_work:, ledger:, key:, authorize:, root:)
        unless authentication.instance_of?(Authentication) && unit_of_work.respond_to?(:call) &&
            authorize.respond_to?(:call) && ledger.respond_to?(:lookup) && ledger.respond_to?(:insert!) &&
            key.is_a?(String) && key.bytesize == 32 && root.is_a?(String) &&
            /\A(?:\/[A-Za-z0-9_-][A-Za-z0-9_.~-]*)*\z/.match?(root) &&
            routes.values.all? { |endpoint| endpoint.shares_transaction?(unit_of_work) }
          raise ArgumentError, 'Replay requires one shared transaction and explicit policy'
        end
        @authentication, @routes, @owner, @ledger, @authorize = authentication, routes.dup.freeze, unit_of_work, ledger, authorize
        @key, @root = key.dup.freeze, root.dup.freeze
      end

      def inspect = '#<ProductionReplay [redacted]>'

      # Only for original, not previously executed requests. Reusing the same
      # key and exact envelope returns the committed receipt without dispatch.
      def record(raw:, credential:, request_id:)
        perform(raw, credential, request_id, :record, true)
      end

      # Dry run by default. Even with execute:true an unrecorded request is
      # NEVER sent. Exact replay means returning its original committed receipt.
      def replay(raw:, credential:, request_id:, execute: false)
        raise ArgumentError unless execute.equal?(true) || execute.equal?(false)
        perform(raw, credential, request_id, :replay, execute)
      end

      private

      def parse(raw)
        doc = Protocol::GroupWire.decode(raw)
        Protocol::GroupWire.keys(doc, %w[method path body ifMatch])
        method, path, body, tag = doc.values_at('method', 'path', 'body', 'ifMatch')
        match = path.is_a?(String) && PATH.match(path)
        raise InvalidRequest unless match && %w[POST PUT PATCH DELETE].include?(method) &&
          (method == 'POST' ? match[2].nil? : !match[2].nil?) && @routes.key?('/' + match[1]) &&
          (method == 'DELETE' ? !doc.key?('body') : body.is_a?(String)) &&
          (!doc.key?('ifMatch') || (method != 'POST' && tag.is_a?(String) && tag.bytesize <= 4096 && !tag.match?(/[[:cntrl:]]/)))
        if body
          raise InvalidRequest unless Protocol::GroupWire.decode(body).is_a?(Hash)
        end
        Request.new(method.freeze, path.freeze, body&.freeze, tag&.freeze)
      rescue Protocol::WireError
        raise InvalidRequest, 'Invalid replay envelope'
      end

      def perform(raw, credential, request_id, mode, execute)
        raise InvalidRequest unless request_id.is_a?(String) && KEY.match?(request_id)
        request = parse(raw)
        principal = @authentication.call(credential)
        # Fresh host authorization also on receipt reads and dry runs. The policy
        # must enforce current resource/actor permissions, not just a debug role.
        raise Forbidden unless @authorize.call(principal: principal, request: request, mode: mode).equal?(true)
        return Result.new(:dry_run, nil, nil) unless execute
        context = [principal.scope.tenant_key, principal.scope.directory_key, @root, request_id]
        key = digest(['key', *context])
        fingerprint = digest(['request', *context, principal.actor_ref, principal.compatibility_profile.to_s,
          request.method, request.path, request.body, request.if_match])
        MutationTransaction::Shared.run(owner: @owner, principal: principal) do |lease|
          entry = @ledger.lookup(scope: principal.scope, key: key)
          if entry
            raise TypeError unless entry.instance_of?(Entry)
            raise Conflict, 'Replay key conflicts' unless entry.fingerprint.is_a?(String) &&
              entry.fingerprint.bytesize == fingerprint.bytesize && OpenSSL.fixed_length_secure_compare(entry.fingerprint, fingerprint)
            response = decrypt(entry.receipt, fingerprint)
            Result.new(:replayed, response[0], response)
          elsif mode == :replay
            Result.new(:unknown, nil, nil)
          else
            response = dispatch(request, principal, lease)
            raise Rejected.new(response) unless [200, 201, 204].include?(response[0])
            receipt = encrypt(response, fingerprint)
            raise TypeError, 'Replay receipt write rejected' unless @ledger.insert!(scope: principal.scope, key: key,
              entry: Entry.new(fingerprint.freeze, receipt.freeze)).equal?(true)
            Result.new(:recorded, response[0], response)
          end
        end
      rescue Rejected => error
        Result.new(:rejected, error.response[0], error.response)
      end

      def dispatch(request, principal, lease)
        kind, id = PATH.match(request.path).captures
        collection = @root + '/' + kind
        env = { 'SCRIPT_NAME' => collection, 'PATH_INFO' => id ? '/' + id : '/', 'REQUEST_METHOD' => request.method,
          'QUERY_STRING' => '', 'CONTENT_TYPE' => 'application/scim+json', 'rack.input' => StringIO.new(request.body || '') }
        env['HTTP_IF_MATCH'] = request.if_match if request.if_match
        status, headers, body = @routes.fetch('/' + kind).call(env, trusted_principal: principal, shared_transaction: lease)
        validate_response([status, headers, body])
      end

      def validate_response(response)
        status, headers, body = response
        unless status.instance_of?(Integer) && status.between?(200, 599) && headers.is_a?(Hash) &&
            (headers.keys - HEADERS).empty? && headers.values.all? { |v| v.is_a?(String) && !v.match?(/[[:cntrl:]]/) } &&
            body.is_a?(Array) && body.size <= 1 && body.all? { |v| v.is_a?(String) }
          raise TypeError, 'Unsupported receipt'
        end
        response
      end

      def digest(parts) = OpenSSL::HMAC.hexdigest('SHA256', @key, JSON.generate(['scimable-replay-v1', *parts]))

      def cipher(mode, nonce)
        c = OpenSSL::Cipher.new('aes-256-gcm')
        c.public_send(mode)
        c.key = OpenSSL::HMAC.digest('SHA256', @key, 'scimable-receipt-v1')
        c.iv = nonce
        c
      end

      def encrypt(response, fingerprint)
        bytes = JSON.generate(response)
        raise InvalidRequest, 'Receipt exceeds budget' if bytes.bytesize > MAX_RECEIPT
        nonce = SecureRandom.random_bytes(12)
        c = cipher(:encrypt, nonce)
        c.auth_data = fingerprint
        ciphertext = c.update(bytes) + c.final
        Base64.strict_encode64(nonce + c.auth_tag(16) + ciphertext)
      end

      def decrypt(receipt, fingerprint)
        raise TypeError unless receipt.is_a?(String) && receipt.bytesize <= (MAX_RECEIPT + 28) * 2
        bytes = Base64.strict_decode64(receipt)
        raise TypeError unless bytes.bytesize.between?(29, MAX_RECEIPT + 28)
        c = cipher(:decrypt, bytes.byteslice(0, 12))
        c.auth_tag = bytes.byteslice(12, 16)
        c.auth_data = fingerprint
        validate_response(JSON.parse(c.update(bytes.byteslice(28..)) + c.final))
      rescue OpenSSL::Cipher::CipherError, ArgumentError, JSON::ParserError
        raise TypeError, 'Invalid stored receipt'
      end
    end
  end
end
