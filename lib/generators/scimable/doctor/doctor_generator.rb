# frozen_string_literal: true

require "rails/generators"

module Scimable
  module Generators
    class DoctorGenerator < ::Rails::Generators::Base
      namespace "scimable:doctor"
      class_option :mode, type: :string, desc: "Expected built integration mode"

      def check_configuration
        require "scimable/rails/integration"
        config = ::Rails.application.config.x.scimable
        unless config.instance_of?(Scimable::RailsIntegration::Configuration) && config.storage
          raise ::Thor::Error, "Build the SCIM configuration before running doctor"
        end
        if options[:mode] && options[:mode] != config.integration_mode.to_s
          raise ::Thor::Error, "Configured integration mode differs from --mode"
        end
        config.storage.verify!
        say "Scimable integration mode: #{config.integration_mode}"
        say "Scimable storage constraints and connection pool: OK"
      rescue ArgumentError => error
        raise ::Thor::Error, error.message
      end
    end
  end
end
