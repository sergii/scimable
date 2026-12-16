# frozen_string_literal: true

require_relative "http_endpoint"
require_relative "users_endpoint"
require_relative "groups_endpoint"
require_relative "custom_resource_endpoint"
require_relative "../protocol/built_in_schemas"
require_relative "capabilities"

module Scimable
  module Rack
    # Mount at the common SCIM root, after the configured resource endpoints.
    # The host owns the route layout and the discovery authorization policy.
    class DiscoveryEndpoint < HttpEndpoint
      CORE = "urn:ietf:params:scim:schemas:core:2.0"
      LIST = Protocol::GroupWire::LIST

      attr_reader :capabilities

      def initialize(authentication:, authorize:, users: nil, groups: nil, on_error: nil, bulk_enabled: false, custom_resources: [])
        unless authentication.instance_of?(Authentication) && authorize.respond_to?(:call) &&
            (users.nil? || users.instance_of?(UsersEndpoint)) && (groups.nil? || groups.instance_of?(GroupsEndpoint)) && (users || groups || !custom_resources.empty?) && custom_resources.is_a?(Array) && custom_resources.all? { |e| e.instance_of?(CustomResourceEndpoint) }
          raise ArgumentError, "Invalid discovery configuration"
        end
        configure_error_reporter(on_error)
        @authentication = authentication
        @authorize = authorize
        @resource_endpoints = { "User" => users, "Group" => groups }.compact.merge(custom_resources.to_h { |e| [e.contract.name, e] }).freeze
        @users = users&.discovery_options
        @groups = groups&.discovery_options
        if @users && @users[:groups_path] && !@groups
          raise ArgumentError, "Group projection requires Groups discovery"
        end
        @capabilities = Capabilities.new(users: @users, groups: @groups, bulk_enabled: bulk_enabled,
          custom: custom_resources.to_h { |e| [e.contract.name, e.discovery_options] })
        builtin = Protocol::BuiltInSchemas.registry(users: @users, groups: @groups)
        external_ids = [("User" if @users&.fetch(:external_ids)), ("Group" if @groups&.fetch(:external_ids))].compact
        @registry = Protocol::SchemaRegistry.new(schemas: builtin.schemas.values + custom_resources.map { |e| e.contract.schema },
          resource_types: builtin.resource_types.values + custom_resources.map { |e| e.contract.definition }, external_id_resources: external_ids)
      end

      def call(env)
        stage = :authentication
        principal = authenticate(env["HTTP_AUTHORIZATION"])
        stage = :authorization
        raise Forbidden unless @authorize.call(principal: principal).equal?(true)
        stage = :discovery
        root = env.fetch("SCRIPT_NAME", "").delete_suffix("/")
        if @users && @users[:groups_path] && @users[:groups_path] != "#{root}/Groups"
          raise ArgumentError, "Group projection path differs from discovery mount"
        end
        path = env.fetch("PATH_INFO", "")
        if path == "/.search"
          return error(405, "Method not allowed", headers: { "allow" => "POST" }) unless env["REQUEST_METHOD"] == "POST"
          stage = :root_search
          return root_search(env, principal, root, search_query(env))
        end
        if ["", "/"].include?(path)
          return error(405, "Method not allowed", headers: { "allow" => "GET" }) unless env["REQUEST_METHOD"] == "GET"
          stage = :root_search
          query = parse_query(env.fetch("QUERY_STRING", ""))
          Protocol::GroupWire.keys(query, Protocol::SearchRequest::PARAMETERS - ["schemas"])
          return root_search(env, principal, root, query)
        end
        return error(405, "Method not allowed", headers: { "allow" => "GET" }) unless env["REQUEST_METHOD"] == "GET"
        Protocol::GroupWire.keys(parse_query(env.fetch("QUERY_STRING", "")), [])
        document = case path
        when "/ServiceProviderConfig" then configuration(root)
        when "/ResourceTypes" then list(resource_types(root).values)
        when "/Schemas" then list(schemas(root).values)
        else
          if path.start_with?("/ResourceTypes/")
            resource_types(root)[path.delete_prefix("/ResourceTypes/")]
          elsif path.start_with?("/Schemas/")
            schemas(root)[path.delete_prefix("/Schemas/")]
          end
        end
        document ? json(200, document) : error(404, "Resource not found")
      rescue Unauthorized
        error(401, "Provisioning authentication required", headers: { "www-authenticate" => 'Bearer realm="scim"' })
      rescue RateLimited
        error(429, "Provisioning rate limit exceeded")
      rescue Forbidden
        error(403, "Discovery operation denied")
      rescue Protocol::WireError => exception
        error(400, "Invalid discovery request", type: exception.scim_type)
      rescue StandardError => exception
        report_error(exception, resource_type: :discovery, operation: nil, stage: stage)
        error(500, "Internal provisioning error")
      end

      private

      # A bounded root query supports either all configured resources or a
      # single resource type. No partial results if a resource denies access.
      def root_search(env, principal, root, query)
        start = [Protocol::GroupWire.integer(query.fetch("startIndex", "1")), 1].max
        count = [[Protocol::GroupWire.integer(query.fetch("count", "100")), 0].max, Protocol::GroupWire::MAX_PAGE].min
        endpoints = @resource_endpoints
        # All valid resource snapshots have a required id. Presence therefore
        # selects exactly the unfiltered collection; it is not a general
        # cross-resource filter compiler and does not scan resource documents.
        if query.key?("filter") && !/\Aid[ \t]+pr\z/i.match?(query.fetch("filter"))
          match = /\Ameta\.resourceType[ \t]+eq[ \t]+"([A-Za-z][A-Za-z0-9_-]{0,127})"\z/i.match(query.fetch("filter"))
          Protocol::GroupWire.fail_wire("Unsupported root filter", "invalidFilter") unless match && (%w[User Group] + endpoints.keys).any? { |name| name.casecmp?(match[1]) }
          endpoints = endpoints.select { |name, _| name.casecmp?(match[1]) }
        end
        projection_query = query.slice(*Protocol::AttributeProjection::PARAMETERS)
        # Validate even when the selected resource type is not configured.
        Protocol::AttributeProjection.new(projection_query, core_schema: Protocol::UserWire::USER,
          extensions: [Protocol::EnterpriseUserAttributes::URN])
        # Authorize and count every selected resource type before fetching any page.
        totals = endpoints.to_h do |name, endpoint|
          _, total = endpoint.root_search_page(header: env["HTTP_AUTHORIZATION"], root_principal: principal,
            query: projection_query, collection: root + @registry.resource_types.fetch(name).fetch(:endpoint), start: 1, count: 0)
          [name, total]
        end
        offset = start - 1
        remaining = count
        rows = []
        endpoints.each do |name, endpoint|
          total = totals.fetch(name)
          if offset >= total
            offset -= total
            next
          end
          break if remaining.zero?
          take = [remaining, total - offset].min
          page, observed_total = endpoint.root_search_page(header: env["HTTP_AUTHORIZATION"], root_principal: principal,
            query: projection_query, collection: root + @registry.resource_types.fetch(name).fetch(:endpoint), start: offset + 1, count: take)
          raise TypeError, "Collection changed during root search" unless observed_total == total
          rows.concat(page)
          remaining -= page.size
          offset = 0
        end
        list_response(rows, start, totals.values.sum)
      end

      def metadata(root, type, path)
        { resourceType: type, location: "#{root}/#{path}" }
      end

      def configuration(root)
        {
          schemas: ["#{CORE}:ServiceProviderConfig"],
          **@capabilities.service_provider_features,
          authenticationSchemes: [{ type: "oauthbearertoken", name: "Bearer token",
            description: "Bearer credentials verified by the host application; no token issuance by Scimable",
            specUri: "https://www.rfc-editor.org/rfc/rfc6750", primary: true }],
          meta: metadata(root, "ServiceProviderConfig", "ServiceProviderConfig")
        }
      end

      def resource_types(root)
        @registry.resource_type_documents(root: root)
      end

      def schemas(root)
        @registry.schema_documents(root: root)
      end

      def list(rows)
        { schemas: [LIST], totalResults: rows.size, startIndex: 1, itemsPerPage: rows.size, Resources: rows }
      end
    end
  end
end
