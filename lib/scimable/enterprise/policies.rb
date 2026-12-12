# frozen_string_literal: true

require 'ipaddr'
require 'json'

module Scimable
  module Enterprise
    # Process-local fixed-window limiter. No unbounded key allocation, no
    # forwarded-header trust. Use a shared atomic store for multiple workers.
    class Budget
      def initialize(limit:, window:, max_keys: 1024, clock: -> { Process.clock_gettime(Process::CLOCK_MONOTONIC) })
        unless [limit, window, max_keys].all? { |v| v.instance_of?(Integer) && v.positive? } && clock.respond_to?(:call)
          raise ArgumentError, 'Invalid budget'
        end
        @limit, @window, @max_keys, @clock = limit, window, max_keys, clock
        @mutex, @counts = Mutex.new, {}
      end

      def consume(scope:, actor_ref: nil)
        raise InvalidScope unless scope.instance_of?(Scope)
        unless actor_ref.nil? || (actor_ref.is_a?(String) && AuthenticatedPrincipal::ACTOR_REFERENCE.match?(actor_ref))
          raise InvalidRequest, "Invalid budget actor"
        end
        key = [scope.tenant_key, scope.directory_key, actor_ref&.dup&.freeze].freeze
        @mutex.synchronize do
          now = @clock.call
          raise TypeError, 'Invalid budget clock' unless now.is_a?(Numeric) && now.finite?
          @counts.delete_if { |_, (start, _)| now >= start + @window }
          if !@counts.key?(key)
            return false if @counts.size >= @max_keys
            @counts[key] = [now, 0]
          end
          entry = @counts.fetch(key)
          return false if entry[1] >= @limit
          entry[1] += 1
          true
        end
      end
    end

    # Counts authentication attempts only after a principal is verified. A
    # directory-wide budget also covers discovery and other authenticated routes.
    class RateLimitedAuthentication
      def initialize(verify:, budget:)
        raise ArgumentError unless verify.respond_to?(:call) && budget.respond_to?(:consume)
        @verify, @budget = verify, budget
      end

      def call(token)
        principal = @verify.call(token)
        raise Unauthorized unless principal.instance_of?(AuthenticatedPrincipal)
        raise RateLimited, 'Directory request budget exceeded' unless @budget.consume(scope: principal.scope)
        principal
      end
    end

    class NetworkAllowlist
      def initialize(app, cidrs:, peer: ->(env) { env['REMOTE_ADDR'] })
        raise ArgumentError unless app.respond_to?(:call) && peer.respond_to?(:call) && cidrs.is_a?(Array) && cidrs.size.between?(1, 128)
        @app, @peer = app, peer
        @networks = cidrs.map { |cidr| IPAddr.new(cidr) }.freeze
      end

      def call(env)
        address = @peer.call(env)
        allowed = begin
          address.is_a?(String) && address.bytesize <= 64 && !address.include?('/') && @networks.any? { |network| network.include?(IPAddr.new(address)) }
        rescue IPAddr::Error
          false
        end
        return @app.call(env) if allowed
        [403, { 'content-type' => 'application/scim+json', 'cache-control' => 'no-store' }, [JSON.generate(schemas: ['urn:ietf:params:scim:api:messages:2.0:Error'], status: '403', detail: 'Provisioning operation denied')]]
      end
    end

    # This is deliberately conservative: count attempts, including aborted
    # transactions. For durable atomic shared budgets supply a host collaborator.
    class DeprovisionGuard
      def initialize(budget:)
        raise ArgumentError unless budget.respond_to?(:consume)
        @budget = budget
      end

      def call(scope:, operation:)
        raise ArgumentError unless %i[deactivate remove].include?(operation)
        raise Forbidden, 'Directory deprovision budget exceeded' unless @budget.consume(scope: scope)
        true
      end
    end
  end
end
