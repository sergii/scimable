# frozen_string_literal: true

require_relative "http_endpoint"
require_relative "users_endpoint"
require_relative "groups_endpoint"

module Scimable
  module Rack
    # Mount at the common SCIM root, after the configured resource endpoints.
    # The host owns the route layout and the discovery authorization policy.
    class DiscoveryEndpoint < HttpEndpoint
      CORE = "urn:ietf:params:scim:schemas:core:2.0"
      LIST = Protocol::GroupWire::LIST

      def initialize(authentication:, authorize:, users: nil, groups: nil, on_error: nil)
        unless authentication.instance_of?(Authentication) && authorize.respond_to?(:call) &&
            (users.nil? || users.instance_of?(UsersEndpoint)) && (groups.nil? || groups.instance_of?(GroupsEndpoint)) && (users || groups)
          raise ArgumentError, "Invalid discovery configuration"
        end
        configure_error_reporter(on_error)
        @authentication = authentication
        @authorize = authorize
        @resource_endpoints = { "User" => users, "Group" => groups }.compact.freeze
        @users = users&.discovery_options
        @groups = groups&.discovery_options
        if @users && @users[:groups_path] && !@groups
          raise ArgumentError, "Group projection requires Groups discovery"
        end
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
          return root_search(env, principal, root)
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
      def root_search(env, principal, root)
        query = search_query(env)
        start = [Protocol::GroupWire.integer(query.fetch("startIndex", "1")), 1].max
        count = [[Protocol::GroupWire.integer(query.fetch("count", "100")), 0].max, Protocol::GroupWire::MAX_PAGE].min
        endpoints = @resource_endpoints
        if query.key?("filter")
          match = /\Ameta\.resourceType[ \t]+eq[ \t]+"(User|Group)"\z/i.match(query.fetch("filter"))
          Protocol::GroupWire.fail_wire("Unsupported root filter", "invalidFilter") unless match
          endpoints = endpoints.select { |name, _| name.casecmp?(match[1]) }
        end
        projection_query = query.slice(*Protocol::AttributeProjection::PARAMETERS)
        # Validate even when the selected resource type is not configured.
        Protocol::AttributeProjection.new(projection_query, core_schema: Protocol::UserWire::USER,
          extensions: [Protocol::EnterpriseUserAttributes::URN])
        # Authorize and count every selected resource type before fetching any page.
        totals = endpoints.to_h do |name, endpoint|
          _, total = endpoint.root_search_page(header: env["HTTP_AUTHORIZATION"], root_principal: principal,
            query: projection_query, collection: "#{root}/#{name}s", start: 1, count: 0)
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
            query: projection_query, collection: "#{root}/#{name}s", start: offset + 1, count: take)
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
          patch: { supported: false }, filter: { supported: false, maxResults: 0 },
          bulk: { supported: false, maxOperations: 0, maxPayloadSize: 0 },
          changePassword: { supported: false }, sort: { supported: false }, etag: { supported: false },
          authenticationSchemes: [{ type: "oauthbearertoken", name: "Bearer token",
            description: "Bearer credentials verified by the host application; no token issuance by Scimable",
            specUri: "https://www.rfc-editor.org/rfc/rfc6750", primary: true }],
          meta: metadata(root, "ServiceProviderConfig", "ServiceProviderConfig")
        }
      end

      def resource_types(root)
        result = {}
        result["User"] = resource_type(root, "User", Protocol::UserWire::USER) if @users
        result["Group"] = resource_type(root, "Group", Protocol::GroupWire::GROUP) if @groups
        result
      end

      def resource_type(root, name, urn)
        { schemas: ["#{CORE}:ResourceType"], id: name, name: name, endpoint: "/#{name}s",
          schema: urn, schemaExtensions: name == "User" && @users.fetch(:enterprise_attributes) ? [{ schema: Protocol::EnterpriseUserAttributes::URN, required: false }] : [], meta: metadata(root, "ResourceType", "ResourceTypes/#{name}") }
      end

      def schemas(root)
        result = {}
        if @users
          urn = Protocol::UserWire::USER
          result[urn] = schema(root, "User", urn, user_attributes, @users)
          if @users.fetch(:enterprise_attributes)
            extension = Protocol::EnterpriseUserAttributes::URN
            result[extension] = { schemas: ["#{CORE}:Schema"], id: extension, name: "EnterpriseUser",
              description: "Optional bounded enterprise attributes", attributes: enterprise_attributes,
              meta: metadata(root, "Schema", "Schemas/#{extension}") }
          end
        end
        if @groups
          urn = Protocol::GroupWire::GROUP
          result[urn] = schema(root, "Group", urn, group_attributes, @groups)
        end
        result
      end

      def schema(root, name, urn, attributes, options)
        # Common attributes are implicit per RFC 7643 section 3.1, not schema-specific fields.
        description = "Bounded #{name} schema; common externalId attribute #{options.fetch(:external_ids) ? 'enabled' : 'disabled'}"
        { schemas: ["#{CORE}:Schema"], id: urn, name: name, description: description,
          attributes: attributes, meta: metadata(root, "Schema", "Schemas/#{urn}") }
      end

      def attribute(name, type: "string", multi: false, **options)
        { name: name, type: type, multiValued: multi, required: false, mutability: "readWrite",
          returned: "default", uniqueness: "none" }.merge(type == "string" ? { caseExact: false } : {}).merge(options)
      end

      def user_attributes
        attrs = [attribute("userName", required: true, uniqueness: "server"), attribute("active", type: "boolean")]
        if @users[:groups_path]
          attrs << attribute("groups", type: "complex", multi: true, mutability: "readOnly",
            description: "Direct group memberships", subAttributes: [
              attribute("value", caseExact: true, mutability: "readOnly"),
              attribute("$ref", type: "reference", referenceTypes: ["Group"], mutability: "readOnly"),
              attribute("type", canonicalValues: ["direct"], mutability: "readOnly")])
        end
        return attrs unless @users.fetch(:profile_attributes)

        profile = Protocol::UserProfileAttributes
        attrs += profile::STRINGS.map { |name| attribute(name) }
        attrs << attribute("name", type: "complex", subAttributes: profile::NAME_FIELDS.map { |name| attribute(name) })
        profile::COLLECTIONS.each do |name|
          attrs << attribute(name, type: "complex", multi: true, subAttributes: [attribute("value", required: true),
            attribute("type"), attribute("primary", type: "boolean")])
        end
        attrs
      end

      def enterprise_attributes
        Protocol::EnterpriseUserAttributes::STRINGS.map { |name| attribute(name) } +
          [attribute("manager", type: "complex", subAttributes: [attribute("value", caseExact: true),
            attribute("$ref", type: "reference", referenceTypes: ["User"])])]
      end

      def group_attributes
        [attribute("displayName", required: true), attribute("members", type: "complex", multi: true,
          description: "Direct user references only", subAttributes: [attribute("value", required: true, caseExact: true, mutability: "immutable")])]
      end

      def list(rows)
        { schemas: [LIST], totalResults: rows.size, startIndex: 1, itemsPerPage: rows.size, Resources: rows }
      end
    end
  end
end
