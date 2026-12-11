# frozen_string_literal: true

require "rails/generators"

module Scimable
  module Generators
    class DoctorGenerator < ::Rails::Generators::Base
      namespace "scimable:doctor"

      def check_configuration
        require "scimable/rails/integration"
        config = ::Rails.application.config.x.scimable
        unless config.instance_of?(Scimable::RailsIntegration::Configuration) && config.storage
          raise ::Thor::Error, "Build the SCIM configuration before running doctor"
        end
        config.storage.verify!
        say "Scimable storage constraints and connection pool: OK"
      rescue ArgumentError => error
        raise ::Thor::Error, error.message
      end
    end
  end
end
