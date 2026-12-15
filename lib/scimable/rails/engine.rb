# frozen_string_literal: true

require "rails"
require "rails/engine"
require_relative "integration"
require_relative "doctor"
require_relative "credential_tasks"

module Scimable
  module RailsIntegration
    # Railtie for generator discovery; all HTTP processing remains Rack-native.
    class Engine < ::Rails::Engine
      rake_tasks do
        namespace :scimable do
          desc "Verify the built SCIM integration and storage constraints"
          task doctor: :environment do
            begin
              ::Rails.application.reload_routes!
              Doctor.check!(::Rails.application.config.x.scimable, mode: ENV["SCIMABLE_MODE"]).each { |line| puts line }
            rescue ArgumentError => error
              abort error.message
            end
          end
          CredentialTasks.install(self)
        end
      end
    end
  end
end
