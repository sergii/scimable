# frozen_string_literal: true

require "rails/generators"
require "rails/generators/active_record"

module Scimable
  module Generators
    class InstallGenerator < ::Rails::Generators::Base
      namespace "scimable:install"
      include ::Rails::Generators::Migration
      class_option :mode, type: :string, default: "dedicated", desc: "dedicated or embedded"

      def self.next_migration_number(dirname)
        ::ActiveRecord::Generators::Base.next_migration_number(dirname)
      end

      def install_files
        unless %w[dedicated embedded].include?(options[:mode])
          raise ::Thor::Error, "Expected --mode=dedicated or --mode=embedded"
        end
        if options[:mode] == "embedded"
          install_embedded
          return
        end
        if File.exist?(File.join(destination_root, "config/scimable/embedded.md"))
          raise ::Thor::Error, "Embedded layout exists; explicit data migration required. No files changed."
        end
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

      def install_embedded
        initializer = File.join(destination_root, "config/initializers/scimable.rb")
        guide = File.join(destination_root, "config/scimable/embedded.md")
        expected = <<~RUBY_CODE
          # Embedded integration is explicit; no routes or credentials are installed.
          require "scimable/rails/engine"
          # Build a mount with integration_mode: :embedded using existing scoped models.
          # See config/scimable/embedded.md for the required migration inventory.
        RUBY_CODE
        dedicated_layout = File.exist?(File.join(destination_root, "app/models/scim")) ||
          File.exist?(File.join(destination_root, "app/models/scim.rb")) ||
          %w[directory user group membership].any? { |name| File.exist?(File.join(destination_root, "app/models/scim_#{name}.rb")) } ||
          Dir.glob(File.join(destination_root, "db/migrate/*_install_scimable.rb")).any?
        if dedicated_layout || (File.exist?(initializer) && (!File.file?(initializer) || File.read(initializer) != expected)) ||
            (File.exist?(guide) && !File.file?(guide))
          raise ::Thor::Error, "Existing SCIM layout or initializer; review an explicit migration. No files changed."
        end
        create_file "config/initializers/scimable.rb", expected
        create_file "config/scimable/embedded.md", <<~GUIDE
          # Embedded integration inventory

          No business models, routes, tokens or tables are generated.

          1. Select directory-owned user and group assignment models (never a shared login).
          2. Add/backfill tenant_key, directory_key, a stable string SCIM ID and folded label.
          3. Add scoped unique IDs and a scoped unique folded user label; enforce composite directory FKs.
          4. Create or select a directory-scoped membership table with composite user/group FKs and unique membership.
          5. Select nullable string columns for scalar profile attributes and non-null JSON for collections.
          6. Review collisions, account ownership, foreign references, deletion, access and rollback before migration.
          7. Declare EmbeddedMapping or Scimable::Model, configure explicit policy and deprovision guard, build mount and run doctor.

          See the packaged docs/integration/rails.md for mappings and invariants.
          Do not switch the mode of an existing mount without an explicit data/identity migration.
        GUIDE
      end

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
