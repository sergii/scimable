# frozen_string_literal: true

module Scimable
  # Optional trusted host transaction boundary. The callback must synchronously
  # yield once, commit only on success, and return the exact block result.
  class MutationTransaction
    # A Ruby-only, single-fiber lease for explicitly shared outer transactions.
    # Host adapters and journals must use the same actual database transaction.
    class Shared
      def self.run(owner:, principal:, &work)
        raise ArgumentError unless owner.respond_to?(:call) && principal.instance_of?(AuthenticatedPrincipal)
        MutationTransaction.new(owner).call(scope: principal.scope, resource_type: :application,
          operation: :batch, resource_id: nil) do
          lease = new(owner, principal)
          begin
            work.call(lease)
          ensure
            lease.close
          end
        end
      end

      def initialize(owner, principal)
        @owner, @principal, @fiber, @open = owner, principal, Fiber.current, true
      end

      def validate!(owner, principal)
        raise TypeError, "Invalid shared transaction" unless @open && @fiber.equal?(Fiber.current) &&
          @owner == owner && @principal.equal?(principal)
      end

      def close = @open = false
      private_class_method :new
    end

    def initialize(unit_of_work)
      unless unit_of_work.nil? || unit_of_work.respond_to?(:call)
        raise ArgumentError, "Invalid unit of work"
      end
      @unit_of_work = unit_of_work
    end

    def call(**context)
      return yield unless @unit_of_work

      owner = Fiber.current
      open = true
      invoked = false
      completed = false
      violated = false
      response = nil
      result = @unit_of_work.call(**context) do
        if !open || invoked || !Fiber.current.equal?(owner)
          violated = true
          raise TypeError, "Invalid unit of work invocation"
        end
        invoked = true
        response = yield
        completed = true
        response
      end
      unless invoked && completed && !violated && result.equal?(response)
        raise TypeError, "Invalid unit of work result"
      end
      response
    ensure
      open = false
    end
  end
end
