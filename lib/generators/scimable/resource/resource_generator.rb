# frozen_string_literal: true

require "rails/generators"

module Scimable
  module Generators
    class ResourceGenerator < ::Rails::Generators::Base
      namespace "scimable:resource"
      argument :kind, type: :string
      argument :model_name, type: :string

      def create_mapping
        unless %w[users groups].include?(kind) && /\A[A-Z][A-Za-z0-9]*(?:::[A-Z][A-Za-z0-9]*)*\z/.match?(model_name)
          raise ::Thor::Error, "Expected users|groups and an explicit model constant"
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
