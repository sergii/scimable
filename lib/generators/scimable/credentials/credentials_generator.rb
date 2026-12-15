# frozen_string_literal: true

require "rails/generators"
require "rails/generators/active_record"

module Scimable
  module Generators
    class CredentialsGenerator < ::Rails::Generators::Base
      namespace "scimable:credentials"
      include ::Rails::Generators::Migration

      def self.next_migration_number(dirname)
        ::ActiveRecord::Generators::Base.next_migration_number(dirname)
      end

      def install_files
        models = %w[ProvisioningClient ClientCredential CredentialEvent].to_h do |kind|
          path = "app/models/scim/#{kind.underscore}.rb"
          [path, "module Scim\n  class #{kind} < ::ApplicationRecord\n    self.table_name = \"scim_#{kind.underscore.pluralize}\"\n  end\nend\n"]
        end
        migrations = File.join(destination_root, "db/migrate")
        existing = Dir.glob(File.join(migrations, "*_install_scimable_credentials.rb"))
        unless File.file?(File.join(destination_root, "app/models/scim/directory.rb"))
          raise ::Thor::Error, "Install or explicitly map a dedicated directory first"
        end
        if models.any? { |path, body| File.exist?(File.join(destination_root, path)) && (!File.file?(File.join(destination_root, path)) || File.read(File.join(destination_root, path)) != body) } ||
            existing.size > 1 || (existing.any? && !models.keys.all? { |path| File.file?(File.join(destination_root, path)) })
          raise ::Thor::Error, "Existing credential layout requires explicit migration; no files changed"
        end
        models.each { |path, body| create_file path, body }
        return if existing.any?
        source = File.read(File.expand_path("../../../scimable/rails/credential_schema.rb", __dir__))
        body = source.split("      def install(migration)\n", 2).last.split("\n      end\n", 2).first
        body = body.gsub(/\bmigration\./, "").lines.map { |line| line.delete_prefix("    ") }.join
        version = ::ActiveRecord::Migration.current_version
        number = self.class.next_migration_number(migrations)
        create_file "db/migrate/#{number}_install_scimable_credentials.rb", <<~RUBY_CODE
          class InstallScimableCredentials < ActiveRecord::Migration[#{version}]
            def up
          #{body}
            end

            def down
              %i[scim_credential_events scim_client_credentials scim_provisioning_clients].each { |table| drop_table(table) }
            end
          end
        RUBY_CODE
      end
    end
  end
end
