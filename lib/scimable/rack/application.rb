# frozen_string_literal: true

require_relative "discovery_endpoint"
require_relative "bulk_endpoint"

module Scimable
  module Rack
    # One mountable SCIM root. Resource and discovery endpoints retain their
    # existing authentication, policy, wire validation and adapter contracts.
    class Application < HttpEndpoint
      def initialize(authentication:, authorize_discovery:, users: nil, groups: nil, on_error: nil, route_scope: nil, authorize_bulk: nil, cycle_unit_of_work: nil)
        raise ArgumentError, "Invalid authentication" unless authentication.instance_of?(Authentication)

        authentication = authentication.bound_to(route_scope) unless route_scope.nil?
        @authentication = authentication
        configure_error_reporter(on_error)
        @users = build_endpoint(UsersEndpoint, users, authentication, on_error)
        @groups = build_endpoint(GroupsEndpoint, groups, authentication, on_error)
        @groups_path = @users&.discovery_options&.fetch(:groups_path)
        @routes = { "/Users" => @users, "/Groups" => @groups }.compact.freeze
        raise ArgumentError if cycle_unit_of_work && !authorize_bulk
        @bulk = BulkEndpoint.new(authentication: authentication, routes: @routes, authorize: authorize_bulk, on_error: on_error, cycle_unit_of_work: cycle_unit_of_work) unless authorize_bulk.nil?
        @discovery = DiscoveryEndpoint.new(authentication: authentication, authorize: authorize_discovery,
          users: @users, groups: @groups, on_error: on_error, bulk_enabled: !@bulk.nil?)
      end

      # Static mount metadata for trusted host diagnostics, not authorization.
      def capabilities = @discovery.capabilities

      # The same configured credential verifier and resource policies are reused.
      def production_replay(root:, **options)
        raise ArgumentError, "Replay root differs from application mount" if @groups_path && @groups_path != "#{root}/Groups"
        require_relative "../production_replay"
        Diagnostics::ProductionReplay.new(authentication: @authentication, routes: @routes, root: root, **options)
      end

      def call(env)
        root = env.fetch("SCRIPT_NAME", "").delete_suffix("/")
        path = env.fetch("PATH_INFO", "")
        if @groups_path && @groups_path != "#{root}/Groups"
          raise ArgumentError, "Group projection path differs from application mount"
        end

        return @bulk.call(env) if @bulk && path == "/Bulk"

        @routes.each do |prefix, endpoint|
          next unless path == prefix || path.start_with?("#{prefix}/")

          # Do not mutate the caller's environment or decode the path again.
          return endpoint.call(env.merge("SCRIPT_NAME" => root + prefix,
            "PATH_INFO" => path.delete_prefix(prefix)))
        end
        @discovery.call(env)
      rescue StandardError => exception
        report_error(exception, resource_type: :application, operation: nil, stage: :routing)
        error(500, "Internal provisioning error")
      end

      private

      def build_endpoint(type, configuration, authentication, on_error)
        return if configuration.nil?
        unless configuration.is_a?(Hash) && (configuration.keys & %i[authentication on_error]).empty?
          raise ArgumentError, "Invalid resource configuration"
        end

        type.new(**configuration, authentication: authentication, on_error: on_error)
      end
    end
  end
end
