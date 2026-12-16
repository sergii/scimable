# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Internal reference checks. Storage owns the authenticated keys, relation
    # construction and active transaction; this seam never opens a transaction.
    module StorageReferences
      private

      def scoped_reference_exists?(resource, keys, id)
        relation(resource.model, keys).exists?(resource.id => id)
      end

      def validate_manager_reference!(resource, keys, id, manager)
        if manager && (manager == id || !scoped_reference_exists?(resource, keys, manager))
          raise Protocol::WireError.new("Invalid manager reference", scim_type: "invalidValue")
        end
      end

      def member_resolver(keys)
        ->(scope:, member_id:) {
          scope_keys(scope) == keys && scoped_reference_exists?(@users, keys, member_id)
        }
      end
    end

    private_constant :StorageReferences
  end
end
