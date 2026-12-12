# frozen_string_literal: true

require 'scimable'
require 'scimable/protocol/group_wire'

module Scimable
  # Storage/HTTP-client-neutral outbound contract. The trusted host maps each
  # scope to a registered destination and credentials and owns TLS, timeouts,
  # durable delivery state and reconciliation. No automatic retry or network IO.
  module Outbound
    Command = Data.define(:scope, :delivery_id, :method, :path, :body, :if_match) do
      def initialize(scope:, delivery_id:, method:, path:, body: nil, if_match: nil)
        unless scope.instance_of?(Scope) && delivery_id.is_a?(String) && Event::REFERENCE_PATTERN.match?(delivery_id) &&
            %w[POST PUT PATCH DELETE].include?(method) && path.is_a?(String)
          raise InvalidRequest, 'Invalid outbound command'
        end
        pattern = method == 'POST' ? %r{\A/(Users|Groups)\z} : %r{\A/(Users|Groups)/[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z}
        unless pattern.match?(path) && (method == 'DELETE' ? body.nil? : body.is_a?(Hash)) &&
            (if_match.nil? || (method != 'POST' && if_match.is_a?(String) && if_match.ascii_only? && if_match.bytesize <= 512 && /\A"[\x21\x23-\x7e]+"\z/.match?(if_match)))
          raise InvalidRequest, 'Invalid outbound command'
        end
        raw = body && JSON.generate(body)
        Protocol::GroupWire.decode(raw) if raw
        super(scope: scope, delivery_id: delivery_id.dup.freeze, method: method.dup.freeze, path: path.dup.freeze, body: raw&.freeze, if_match: if_match&.dup&.freeze)
      rescue Protocol::WireError, JSON::GeneratorError
        raise InvalidRequest, 'Invalid outbound document'
      end

      def inspect = '#<Scimable::Outbound::Command [redacted]>'
      alias to_s inspect
    end

    Result = Data.define(:outcome, :status)

    class Dispatcher
      def initialize(transport:)
        raise ArgumentError unless transport.respond_to?(:call)
        @transport = transport
      end

      def call(command)
        raise ArgumentError unless command.instance_of?(Command)
        # A delivery ID is a host correlation/idempotency hint, not proof the
        # remote service honors it. All ambiguous outcomes require reconciliation.
        status = begin
          @transport.call(scope: command.scope, delivery_id: command.delivery_id,
            method: command.method, path: command.path, body: command.body, if_match: command.if_match)
        rescue StandardError
          return Result.new(:unknown, nil)
        end
        return Result.new(:unknown, nil) unless status.instance_of?(Integer) && status.between?(100, 599)
        outcome = if [200, 201, 204].include?(status)
          :accepted
        elsif status.between?(400, 499) && ![408, 429].include?(status)
          :rejected
        else
          :unknown
        end
        Result.new(outcome, status)
      end
    end
  end
end
