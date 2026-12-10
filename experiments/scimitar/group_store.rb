# frozen_string_literal: true

require "securerandom"
require "scimable"
require "scimable/testing/list_page"

# Synthetic transport-neutral adapter. Not production storage or authorization.
module GroupsFixture
  class NotFound < Scimable::Error; end

  class MemoryStorage
    def initialize
      @rows = {}
    end

    def transaction
      yield
    end

    def list(scope)
      rows(scope).values.freeze
    end

    def fetch(scope, id)
      rows(scope).fetch(id) { raise NotFound, "Group not found" }
    end

    def insert(scope, row)
      rows(scope)[row.fetch(:id)] = row
    end

    def replace(scope, row, operation: :replace)
      insert(scope, row)
    end

    def delete(scope, id)
      rows(scope).delete(id)
      true
    end

    private

    def rows(scope)
      @rows[[scope.tenant_key, scope.directory_key]] ||= {}
    end
  end

  class Store
    def initialize(resolve_member:, storage: MemoryStorage.new)
      @changes = Scimable::GroupChanges.new(resolve_member: resolve_member)
      @storage = storage
    end

    def call(scope:, operation:, resource_id:, payload:, query:)
      raise Scimable::InvalidScope, "Authenticated scope required" unless scope.instance_of?(Scimable::Scope)

      @storage.transaction do
        case operation
        when :list
          if query.instance_of?(Scimable::ListQuery)
            Scimable::Testing::ListPage.groups(query, @storage.list(scope))
          else
            invalid("Unsupported group query") unless query.nil? || query == {}
            @storage.list(scope)
          end
        when :fetch
          @storage.fetch(scope, resource_id)
        when :create
          @storage.insert(scope, @changes.replacement(scope: scope, id: SecureRandom.uuid, payload: payload))
        when :replace
          old = @storage.fetch(scope, resource_id)
          @storage.replace(scope, @changes.replacement(scope: scope, id: old.fetch(:id), payload: payload, current: old.fetch(:member_ids)))
        when :patch
          old = @storage.fetch(scope, resource_id)
          @storage.replace(scope, @changes.patch(scope: scope, original: old, payload: payload), operation: :patch)
        when :remove
          old = @storage.fetch(scope, resource_id)
          @storage.delete(scope, old.fetch(:id))
        else
          invalid("Unsupported group operation")
        end
      end
    end

    private

    def invalid(message)
      raise Scimable::InvalidRequest, message
    end
  end
end
