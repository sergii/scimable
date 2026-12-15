# frozen_string_literal: true

require_relative "storage"

module Scimable
  module RailsIntegration
    # Same scoped repository and protocol adapter, with explicit host mappings.
    class EmbeddedStorage < Storage
      def initialize(directory:, membership:, users:, groups:, deprovision_guard:, custom_resources: [], **options)
        unless deprovision_guard.respond_to?(:call) && custom_resources.empty?
          raise ArgumentError, "Embedded mode requires a deprovision guard and explicit supported mappings"
        end
        super(directory: directory, membership: membership, users: users, groups: groups,
          deprovision_guard: deprovision_guard, custom_resources: custom_resources, **options)
      end

      private

      def execute_builtin(kind, keys, op, id, payload, query)
        guard_deprovision(keys, :remove_group) if kind == :groups && op == :remove
        super
      end
    end
  end
end
