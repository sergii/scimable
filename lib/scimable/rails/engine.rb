# frozen_string_literal: true

require "rails"
require "rails/engine"
require_relative "integration"

module Scimable
  module RailsIntegration
    # Railtie for generator discovery; all HTTP processing remains Rack-native.
    class Engine < ::Rails::Engine
    end
  end
end
