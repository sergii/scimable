# frozen_string_literal: true

require_relative "discovery_endpoint"
require_relative "bulk_endpoint"
require_relative "custom_resource_endpoint"

module Scimable
  module Rack
    # One mountable SCIM root. Resource and discovery endpoints retain their
    # existing authentication, policy, wire validation and adapter contracts.
    class Application < HttpEndpoint
      def initialize(authentication:, authorize_discovery:, users: nil, groups: nil, on_error: nil, route_scope: nil, authorize_bulk: nil, cycle_unit_of_work: nil, custom_resources: [])
        raise ArgumentError, "Invalid authentication" unless authentication.instance_of?(Authentication)

        authentication = authentication.bound_to(route_scope) unless route_scope.nil?
        @authentication = authentication
        configure_error_reporter(on_error)
        @users = build_endpoint(UsersEndpoint, users, authentication, on_error)
        @groups = build_endpoint(GroupsEndpoint, groups, authentication, on_error)
        @groups_path = @users&.discovery_options&.fetch(:groups_path)
        unless custom_resources.is_a?(Array) && custom_resources.size <= 16 && custom_resources.all? { |c| c.is_a?(Hash) }
          raise ArgumentError, "Invalid custom resource configurations"
        end
        custom = custom_resources.map { |c| build_endpoint(CustomResourceEndpoint, c, authentication, on_error) }
        names = custom.map { |e| e.contract.name.downcase }
        paths = custom.map { |e| e.contract.endpoint.downcase }
        raise ArgumentError, "Duplicate custom resource" unless names.uniq == names && paths.uniq == paths
        builtin = { "/Users" => @users, "/Groups" => @groups }.compact
        @routes = builtin.merge(custom.to_h { |e| [e.contract.endpoint, e] }).freeze
        raise ArgumentError if cycle_unit_of_work && !authorize_bulk
        @bulk = BulkEndpoint.new(authentication: authentication, routes: builtin.freeze, authorize: authorize_bulk, on_error: on_error, cycle_unit_of_work: cycle_unit_of_work) unless authorize_bulk.nil?
        @discovery = DiscoveryEndpoint.new(authentication: authentication, authorize: authorize_discovery,
          users: @users, groups: @groups, on_error: on_error, bulk_enabled: !@bulk.nil?, custom_resources: custom)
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
