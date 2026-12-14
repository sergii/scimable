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
        models = %w[Directory User Group Membership].to_h do |kind|
          path = "app/models/scim/#{kind.underscore}.rb"
          table = "scim_#{kind.underscore.pluralize}"
          [path, "module Scim\n  class #{kind} < ::ApplicationRecord\n    self.table_name = \"#{table}\"\n  end\nend\n"]
        end
        verify_model_layout!(models)
        models.each { |path, content| create_file path, content }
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
          # Dedicated models: Scim::Directory, Scim::User, Scim::Group, Scim::Membership.
          # See docs/integration/rails.md in the Scimable gem for the mount example.
        RUBY_CODE
      end

      private

      # Refuse conflicting layouts before writing any files. Existing applications
      # keep their explicit model mapping; renaming application constants is manual.
      def verify_model_layout!(models)
        legacy = %w[directory user group membership].any? do |kind|
          File.exist?(File.join(destination_root, "app/models/scim_#{kind}.rb"))
        end
        namespace = File.join(destination_root, "app/models/scim")
        existing_namespace = File.exist?("#{namespace}.rb") ||
          (File.exist?(namespace) && !File.directory?(namespace))
        if legacy || existing_namespace
          raise ::Thor::Error, "Existing SCIM model layout; keep your explicit mapping or migrate the namespace manually. No files changed."
        end
        conflict = models.any? do |path, content|
          target = File.join(destination_root, path)
          File.exist?(target) && (!File.file?(target) || File.read(target) != content)
        end
        if conflict
          raise ::Thor::Error, "Existing custom SCIM models; keep your explicit mapping. No files changed."
        end
        migration_exists = Dir.glob(File.join(destination_root, "db/migrate/*_install_scimable.rb")).any?
        if migration_exists && !models.keys.all? { |path| File.file?(File.join(destination_root, path)) }
          raise ::Thor::Error, "Existing SCIM migration with incomplete model layout; review the explicit mapping. No files changed."
        end
      end
    end
  end
end
