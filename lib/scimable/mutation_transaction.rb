# frozen_string_literal: true

module Scimable
  # Optional trusted host transaction boundary. The callback must synchronously
  # yield once, commit only on success, and return the exact block result.
  class MutationTransaction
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
