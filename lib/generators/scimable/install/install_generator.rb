# frozen_string_literal: true

require "rails/generators"
require "rails/generators/active_record"

module Scimable
  module Generators
    class InstallGenerator < ::Rails::Generators::Base
      namespace "scimable:install"
      include ::Rails::Generators::Migration

      def self.next_migration_number(dirname)
        ::ActiveRecord::Generators::Base.next_migration_number(dirname)
      end

      def install_files
        %w[Directory User Group Membership].each do |kind|
          name = "Scim#{kind}"
          create_file "app/models/#{name.underscore}.rb", "class #{name} < ApplicationRecord\nend\n"
        end
        # Store the concrete migration, not a dependency on a future gem helper.
        source = File.read(File.expand_path("../../../scimable/rails/schema.rb", __dir__))
        body = source.split("      def install(migration)\n", 2).last.split("\n      end\n", 2).first
        body = body.gsub(/\bmigration\./, "").lines.map { |line| line.delete_prefix("    ") }.join
        version = ::ActiveRecord::Migration.current_version
        migrations = File.join(destination_root, "db/migrate")
        unless Dir.glob(File.join(migrations, "*_install_scimable.rb")).any?
          number = self.class.next_migration_number(migrations)
          create_file "db/migrate/#{number}_install_scimable.rb", <<~RUBY_CODE
          class InstallScimable < ActiveRecord::Migration[#{version}]
            def up
          #{body}
            end

            def down
              %i[scim_memberships scim_groups scim_users scim_directories].each { |table| drop_table(table) }
            end
          end
          RUBY_CODE
        end
        create_file "config/initializers/scimable.rb", <<~RUBY_CODE
          # Configure trusted credential verification and authorization before mounting.
          # No routes or default credentials are installed automatically.
          require "scimable/rails/engine"
          # See docs/integration/rails.md in the Scimable gem for the mount example.
        RUBY_CODE
      end
    end
  end
end
