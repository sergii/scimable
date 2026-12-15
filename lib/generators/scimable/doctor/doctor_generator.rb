# frozen_string_literal: true

require "rails/generators"

module Scimable
  module Generators
    class DoctorGenerator < ::Rails::Generators::Base
      namespace "scimable:doctor"
      class_option :mode, type: :string, desc: "Expected built integration mode"

      def check_configuration
        require "scimable/rails/integration"
        require "scimable/rails/doctor"
        Scimable::RailsIntegration::Doctor.check!(::Rails.application.config.x.scimable,
          mode: options[:mode]).each { |line| say line }
      rescue ArgumentError => error
        raise ::Thor::Error, error.message
      end
    end
  end
end
