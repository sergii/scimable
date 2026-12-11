# frozen_string_literal: true

module Scimable
  module RailsIntegration
    # Installation migration helper. Copy the generated schema into the host's
    # versioned migration; application code never creates tables at boot.
    module Schema
      module_function

      def install(migration)
        collation = migration.connection.adapter_name == "PostgreSQL" ? { collation: "C" } : {}
        migration.create_table(:scim_directories) do |t|
          t.string :tenant_key, null: false, **collation
          t.string :directory_key, null: false, **collation
        end
        migration.add_index :scim_directories, %i[tenant_key directory_key], unique: true, name: "scim_directory_scope"
        { scim_users: :user_name, scim_groups: :display_name }.each do |table, label|
          migration.create_table(table) do |t|
            t.string :tenant_key, null: false, **collation
            t.string :directory_key, null: false, **collation
            t.string :scim_id, null: false, **collation
            t.string label, null: false, **collation
            t.string :name_key, null: false, **collation
            t.boolean :active, null: false, default: true if table == :scim_users
          end
          migration.add_index table, %i[tenant_key directory_key scim_id], unique: true, name: "#{table}_scope_id"
          migration.add_index table, %i[tenant_key directory_key name_key], unique: table == :scim_users, name: "#{table}_scope_name"
          migration.add_foreign_key table, :scim_directories, column: %i[tenant_key directory_key], primary_key: %i[tenant_key directory_key]
        end
        migration.create_table(:scim_memberships) do |t|
          t.string :tenant_key, null: false, **collation
          t.string :directory_key, null: false, **collation
          t.string :group_id, null: false, **collation
          t.string :user_id, null: false, **collation
        end
        migration.add_index :scim_memberships, %i[tenant_key directory_key group_id user_id], unique: true, name: "scim_membership_scope_group_user"
        migration.add_index :scim_memberships, %i[tenant_key directory_key user_id group_id], name: "scim_membership_scope_user_group"
        { scim_users: :user_id, scim_groups: :group_id }.each do |table, column|
          migration.add_foreign_key :scim_memberships, table, column: [:tenant_key, :directory_key, column], primary_key: %i[tenant_key directory_key scim_id]
        end
      end

      def uninstall(migration)
        %i[scim_memberships scim_groups scim_users scim_directories].each { |table| migration.drop_table(table) }
      end
    end
  end
end
