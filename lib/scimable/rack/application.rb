# frozen_string_literal: true

require_relative "discovery_endpoint"

module Scimable
  module Rack
    # One mountable SCIM root. Resource and discovery endpoints retain their
    # existing authentication, policy, wire validation and adapter contracts.
    class Application < HttpEndpoint
      def initialize(authentication:, authorize_discovery:, users: nil, groups: nil, on_error: nil, route_scope: nil)
        raise ArgumentError, "Invalid authentication" unless authentication.instance_of?(Authentication)

        authentication = authentication.bound_to(route_scope) unless route_scope.nil?
        configure_error_reporter(on_error)
        @users = build_endpoint(UsersEndpoint, users, authentication, on_error)
        @groups = build_endpoint(GroupsEndpoint, groups, authentication, on_error)
        @discovery = DiscoveryEndpoint.new(authentication: authentication, authorize: authorize_discovery,
          users: @users, groups: @groups, on_error: on_error)
        @groups_path = @users&.discovery_options&.fetch(:groups_path)
        @routes = { "/Users" => @users, "/Groups" => @groups }.compact.freeze
      end

      # Static mount metadata for trusted host diagnostics, not authorization.
      def capabilities = @discovery.capabilities

      def call(env)
        root = env.fetch("SCRIPT_NAME", "").delete_suffix("/")
        path = env.fetch("PATH_INFO", "")
        if @groups_path && @groups_path != "#{root}/Groups"
          raise ArgumentError, "Group projection path differs from application mount"
        end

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
