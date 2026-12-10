# frozen_string_literal: true

require_relative "group_store"

module GroupsFixture
  # Internal lifecycle fixture, not a SCIM wire adapter or access policy.
  class IdentityLifecycle
    def initialize(storage:)
      @storage = storage
    end

    def call(scope:, operation:, resource_id:, payload:, query:)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)

      @storage.transaction do
        case operation
        when :fetch
          @storage.fetch_user(scope, resource_id)
        when :patch
          unless payload.is_a?(Hash) && payload.keys == [:active] &&
              (payload[:active].equal?(true) || payload[:active].equal?(false))
            raise Scimable::InvalidRequest, "Active must be boolean"
          end

          @storage.set_user_active(scope, resource_id, payload.fetch(:active))
        when :remove
          @storage.delete_user(scope, resource_id)
        else
          raise Scimable::InvalidRequest, "Unsupported identity lifecycle operation"
        end
      end
    end
  end
end
