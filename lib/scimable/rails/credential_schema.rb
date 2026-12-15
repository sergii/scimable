# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Separate, opt-in migration; never mutate an already installed schema.
    module CredentialSchema
      module_function

      def install(migration)
        collation = migration.connection.adapter_name == "PostgreSQL" ? { collation: "C" } : {}
        migration.create_table(:scim_provisioning_clients) do |t|
          t.string :tenant_key, null: false, **collation
          t.string :directory_key, null: false, **collation
          t.string :client_id, null: false, **collation
          t.string :actor_ref, null: false, **collation
          t.bigint :disabled_at
        end
        migration.add_index :scim_provisioning_clients, %i[tenant_key directory_key client_id], unique: true, name: "scim_client_scope"
        migration.add_index :scim_provisioning_clients, :client_id, unique: true, name: "scim_client_public_id"
        migration.add_foreign_key :scim_provisioning_clients, :scim_directories, column: %i[tenant_key directory_key], primary_key: %i[tenant_key directory_key]
        migration.create_table(:scim_client_credentials) do |t|
          t.string :tenant_key, null: false, **collation
          t.string :directory_key, null: false, **collation
          t.string :client_id, null: false, **collation
          t.string :credential_id, null: false, **collation
          t.string :purpose, null: false, **collation
          t.string :key_version, null: false, **collation
          t.string :fingerprint, null: false, **collation
          t.bigint :not_before, null: false
          t.bigint :expires_at, null: false
          t.bigint :revoked_at
        end
        migration.add_index :scim_client_credentials, %i[tenant_key directory_key client_id credential_id], unique: true, name: "scim_credential_scope"
        migration.add_index :scim_client_credentials, :credential_id, unique: true, name: "scim_credential_public_id"
        migration.add_index :scim_client_credentials, %i[key_version fingerprint], unique: true, name: "scim_credential_fingerprint"
        migration.add_foreign_key :scim_client_credentials, :scim_provisioning_clients, column: %i[tenant_key directory_key client_id], primary_key: %i[tenant_key directory_key client_id]
        migration.add_check_constraint :scim_client_credentials, "expires_at > not_before AND not_before >= 0", name: "scim_credential_lifetime"
        migration.create_table(:scim_credential_events) do |t|
          t.string :tenant_key, null: false, **collation
          t.string :directory_key, null: false, **collation
          t.string :client_id, null: false, **collation
          t.string :credential_id, null: false, **collation
          t.string :event_id, null: false, **collation
          t.string :operation, null: false
          t.string :operator_ref, null: false
          t.bigint :occurred_at, null: false
        end
        migration.add_index :scim_credential_events, :event_id, unique: true
        migration.add_foreign_key :scim_credential_events, :scim_client_credentials, column: %i[tenant_key directory_key client_id credential_id], primary_key: %i[tenant_key directory_key client_id credential_id]
      end
    end
  end
end
