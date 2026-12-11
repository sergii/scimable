# frozen_string_literal: true

require 'json'
require 'securerandom'
require 'openssl'

module Scimable
  module Enterprise
    # Called before the host commits, after validated response serialization.
    # Both writers MUST persist on the mutation's actual outer transaction.
    # Returning true is a contract acknowledgement, not proof of durability.
    # No network delivery or exporter call belongs in these writers.
    class MutationJournal
      def initialize(key:, audit:, outbox: nil, clock: -> { Time.now.utc })
        unless key.is_a?(String) && key.bytesize >= 32 && audit.respond_to?(:call) && (outbox.nil? || outbox.respond_to?(:call)) && clock.respond_to?(:call)
          raise ArgumentError, 'Invalid journal configuration'
        end
        @key, @audit, @outbox, @clock = key.dup.freeze, audit, outbox, clock
      end

      def inspect = "#<Scimable::Enterprise::MutationJournal [redacted]>"

      def call(principal:, resource_type:, operation:, resource_id:, response:)
        raise TypeError unless principal.instance_of?(AuthenticatedPrincipal) && Event::RESOURCE_TYPES.include?(resource_type) && %i[create replace patch remove].include?(operation)
        status = response.fetch(0)
        raise TypeError unless status == { create: 201, replace: 200, patch: 200, remove: 204 }.fetch(operation)
        id = resource_id || JSON.parse(response.fetch(2).fetch(0)).fetch('id')
        raise TypeError unless id.is_a?(String) && id.bytesize.between?(1, 256)
        scope = principal.scope
        # Pseudonymize all scope/actor/resource references before serialization.
        opaque_scope = Scope.new(tenant_key: ref('tenant', scope.tenant_key), directory_key: ref('directory', scope.tenant_key, scope.directory_key))
        type = { create: 'created', replace: 'updated', patch: 'updated', remove: 'deleted' }.fetch(operation)
        event = Event.new(type: "scimable.#{resource_type}.#{type}", event_id: SecureRandom.uuid,
          correlation_id: SecureRandom.uuid, occurred_at: @clock.call, scope: opaque_scope,
          actor_ref: ref('actor', scope.tenant_key, scope.directory_key, principal.actor_ref),
          resource_ref: ref('resource', scope.tenant_key, scope.directory_key, resource_type, id), operation: operation)
        raise TypeError, 'Mandatory audit write rejected' unless @audit.call(event).equal?(true)
        raise TypeError, 'Outbox write rejected' if @outbox && !@outbox.call(event).equal?(true)
        true
      end

      private

      def ref(*parts)
        OpenSSL::HMAC.hexdigest('SHA256', @key, JSON.generate(['scimable-journal-v1', *parts]))
      end
    end

    # Duck-typed OpenTelemetry tracer API. Host provides tracer/SDK/exporter;
    # never records URLs, headers, exception messages, bodies or identifiers.
    class Telemetry
      def initialize(app, tracer:)
        raise ArgumentError unless app.respond_to?(:call) && tracer.respond_to?(:start_span)
        @app, @tracer = app, tracer
      end

      def call(env)
        span = begin
          @tracer.start_span('scimable.request')
        rescue StandardError
          nil
        end
        response = @app.call(env)
        status = response.fetch(0)
        set_status(span, status) if status.instance_of?(Integer) && status.between?(100, 599)
        response
      rescue StandardError
        set_status(span, 500)
        raise
      ensure
        begin
          span&.finish
        rescue StandardError
          nil
        end
      end

      private

      def set_status(span, status)
        span&.set_attribute('http.response.status_code', status)
      rescue StandardError
        nil
      end
    end
  end
end
