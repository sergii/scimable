# frozen_string_literal: true

module Scimable
  module RailsIntegration
    module Doctor
      module_function

      def check!(config, mode: nil)
        unless config.instance_of?(Configuration) && config.storage
          raise ArgumentError, "Build the SCIM configuration before running doctor"
        end
        if mode && mode != config.integration_mode.to_s
          raise ArgumentError, "Configured integration mode differs from expected mode"
        end
        config.storage.verify!
        ["Scimable integration mode: #{config.integration_mode}",
          "Scimable storage constraints and connection pool: OK"]
      end
    end
  end
end
