# frozen_string_literal: true

require "rails/generators"

module Scimable
  module Generators
    class ResourceGenerator < ::Rails::Generators::Base
      namespace "scimable:resource"
      argument :kind, type: :string
      argument :model_name, type: :string
      class_option :mode, type: :string, default: "dedicated"

      def create_mapping
        unless %w[users groups].include?(kind) && /\A[A-Z][A-Za-z0-9]*(?:::[A-Z][A-Za-z0-9]*)*\z/.match?(model_name)
          raise ::Thor::Error, "Expected users|groups and an explicit model constant"
        end
        unless %w[dedicated embedded].include?(options[:mode])
          raise ::Thor::Error, "Expected --mode=dedicated or --mode=embedded"
        end
        if options[:mode] == "embedded"
          singular = kind == "users" ? "user" : "group"
          attribute = kind == "users" ? "userName" : "displayName"
          active = kind == "users" ? "\n#   m.attribute :active, maps_to: :enabled" : ""
          create_file "config/scimable/#{kind}.rb", <<~RUBY_CODE
            # Review existing model columns and ownership before enabling this mapping.
            # mapping = Scimable::RailsIntegration::EmbeddedMapping.define(:#{singular},
            #   model: #{model_name}, id: :scim_id, folded_label: :name_key,
            #   ownership: :directory_assignment, delete: :destroy_assignment) do |m|
            #   m.attribute :#{attribute}, maps_to: :#{kind == "users" ? "email" : "name"}#{active}
            # end
            # config.embedded_resource mapping
          RUBY_CODE
          return
        end
        label = kind == "users" ? "user_name" : "display_name"
        active = kind == "users" ? ", active: :active" : ""
        create_file "config/scimable/#{kind}.rb", <<~RUBY_CODE
          # Add this mapping inside your Scimable configuration block.
          # config.resource :#{kind}, model: #{model_name}, id: :scim_id,
          #   label: :#{label}, folded_label: :name_key#{active}
        RUBY_CODE
      end
    end
  end
end
