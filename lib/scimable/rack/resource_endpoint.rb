# frozen_string_literal: true

require_relative "http_endpoint"
require_relative "../protocol/search_request"
require_relative "../mutation_transaction"
require_relative "../protocol/filter_evaluator"
require_relative "../protocol/built_in_schemas"
require_relative "../protocol/patch_application"

module Scimable
  module Rack
    # Explicitly mounted Rack endpoint. No engine, global configuration or storage.
    # Collaborators must be thread-safe and enforce scoped persistence.
    class ResourceEndpoint < HttpEndpoint
      ID = /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/

      def initialize(authentication:, authorize:, adapter:, on_error: nil, unit_of_work: nil, filter_adapter: nil, patch_adapter: nil, mutation_journal: nil)
        unless authentication.instance_of?(Authentication) && [authorize, adapter].all? { |item| item.respond_to?(:call) }
          raise ArgumentError, "Invalid endpoint configuration"
        end
        unless filter_adapter.nil? || filter_adapter.respond_to?(:call)
          raise ArgumentError, "Invalid filter adapter"
        end
        @filter_gateway = Provisioning.new(authorize: authorize, adapter: filter_adapter) if filter_adapter
        unless patch_adapter.nil? || (patch_adapter.respond_to?(:call) && unit_of_work.respond_to?(:call))
          raise ArgumentError, "Generic PATCH requires a callable adapter and unit of work"
        end
        @patch_gateway = Provisioning.new(authorize: authorize, adapter: patch_adapter) if patch_adapter
        configure_error_reporter(on_error)
        @authentication = authentication
        unless mutation_journal.nil? || (mutation_journal.respond_to?(:call) && unit_of_work.respond_to?(:call))
          raise ArgumentError, "Mutation journal requires a unit of work"
        end
        @mutation_journal = mutation_journal
        @mutation_transaction = MutationTransaction.new(unit_of_work)
        @gateway = Provisioning.new(authorize: authorize, adapter: adapter)
      end

      def call(env)
        stage = :authentication
        principal = authenticate(env["HTTP_AUTHORIZATION"])
        stage = :routing
        path = env.fetch("PATH_INFO", "")
        search = path == "/.search"
        if search
          return error(405, "Method not allowed", headers: { "allow" => "POST" }) unless env["REQUEST_METHOD"] == "POST"
          id = nil
          operation = :list
          query = search_query(env)
        else
          id = path.delete_prefix("/") unless ["", "/"].include?(path)
          return error(404, "Resource not found") if id && (!id.ascii_only? || !ID.match?(id))
          operation = route(env["REQUEST_METHOD"], id)
          return error(405, "Method not allowed", headers: { "allow" => id ? "GET, PUT, PATCH, DELETE" : "GET, POST" }) unless operation
          query = parse_query(env.fetch("QUERY_STRING", ""))
        end
        collection = env.fetch("SCRIPT_NAME", "").delete_suffix("/")
        dispatch = dispatcher(principal, operation, id)

        stage = :resource_operation
        dispatch_operation(operation, id, query, collection, dispatch, env, principal)
      rescue Unauthorized
        error(401, "Provisioning authentication required", headers: { "www-authenticate" => 'Bearer realm="scim"' })
      rescue RateLimited
        error(429, "Provisioning rate limit exceeded")
      rescue Forbidden
        error(403, "Provisioning operation denied")
      rescue Conflict
        error(409, "Resource conflicts with existing resource", type: "uniqueness")
      rescue NotFound
        error(404, "Resource not found")
      rescue Protocol::WireError => exception
        error(400, "Invalid provisioning request", type: exception.scim_type)
      rescue InvalidRequest
        error(400, "Invalid provisioning request", type: "invalidValue")
      rescue StandardError => exception
        report_error(exception, resource_type: resource_type, operation: operation, stage: stage)
        # Never expose host exceptions or credentials in protocol responses.
        error(500, "Internal provisioning error")
      end

      # Internal root-search seam. Re-authenticate with this resource's verifier
      # and require the same identity plus its ordinary list authorization.
      def root_search_page(header:, root_principal:, query:, collection:, start:, count:)
        principal = authenticate(header)
        unless principal.scope.tenant_key == root_principal.scope.tenant_key &&
            principal.scope.directory_key == root_principal.scope.directory_key && principal.actor_ref == root_principal.actor_ref &&
            principal.compatibility_profile == root_principal.compatibility_profile
          raise Forbidden
        end
        projection = projection_for(query)
        rows, total = collection_page(ListQuery.new(start_index: start, count: count), collection, dispatcher(principal, :list, nil))
        [rows.map { |row| projection.call(row) }, total]
      end

      private

      def configure_protocol(resource, options)
        return unless @filter_gateway || @patch_gateway
        registry = Protocol::BuiltInSchemas.registry(users: resource == "User" ? options : nil,
          groups: resource == "Group" ? options : nil)
        if @filter_gateway
          @filter_resource = resource.freeze
          @filter_compiler = Protocol::Filter::Compiler.new(registry: registry, resource_type: resource)
        end
        if @patch_gateway
          @patch_engine = Protocol::Patch::Application.new(registry: registry, resource_type: resource)
        end
      end

      def generic_patch_response(id, collection, projection, env, principal)
        mutation = @patch_engine.prepare(raw: read_raw_body(env))
        payload = { mutation: mutation }.freeze
        mutation_response(principal, :patch, id) do
          row = @patch_gateway.call_authenticated(principal: principal, operation: :patch, resource_id: id, payload: payload)
          json(200, projection.call(resource(row, collection, expected_id: id)))
        end
      end

      def generic_filter_query(query)
        return unless @filter_compiler && query.key?("filter")
        Protocol::GroupWire.keys(query, %w[startIndex count filter])
        start = [Protocol::GroupWire.integer(query.fetch("startIndex", "1")), 1].max
        count = [[Protocol::GroupWire.integer(query.fetch("count", "100")), 0].max, ListQuery::MAX_COUNT].min
        FilterListQuery.new(resource_type: @filter_resource, start_index: start, count: count,
          plan: @filter_compiler.compile(query.fetch("filter")))
      end

      def mutation_response(principal, operation, id, &work)
        @mutation_transaction.call(scope: principal.scope, resource_type: resource_type,
          operation: operation, resource_id: id) do
          response = work.call
          if @mutation_journal
            # Persist metadata inside the same transaction, before commit.
            unless @mutation_journal.call(principal: principal, resource_type: resource_type, operation: operation, resource_id: id, response: response).equal?(true)
              raise TypeError, "Mutation journal rejected write"
            end
          end
          response
        end
      end

      def dispatcher(principal, operation, id)
        ->(**arguments) do
          generic = arguments[:query].instance_of?(FilterListQuery)
          gateway = generic ? @filter_gateway : @gateway
          raise InvalidRequest unless gateway
          gateway.call_authenticated(principal: principal, operation: operation, resource_id: id, **arguments)
        end
      end

      def collection_page(query, collection, dispatch)
        result = dispatch.call(query: query)
        raise TypeError, "Invalid adapter collection" unless result.instance_of?(ListResult)
        result.validate_for!(query)
        rows = result.rows.map { |row| resource(row, collection) }
        ids = rows.map { |row| row.fetch(row.key?("id") ? "id" : :id) }
        raise TypeError, "Duplicate adapter resource" unless ids.uniq.size == ids.size
        if query.instance_of?(FilterListQuery)
          unless rows.all? { |row| query.plan.match?(JSON.parse(JSON.generate(row))) }
            raise TypeError, "Adapter returned nonmatching resource"
          end
        elsif query.attribute && !rows.all? { |row| query.matches?(filter_value(row, query.attribute)) }
          raise TypeError, "Adapter returned nonmatching resource"
        end
        [rows, result.total_results]
      end

      def route(method, id)
        (id ? { "GET" => :fetch, "PUT" => :replace, "PATCH" => :patch, "DELETE" => :remove } :
          { "GET" => :list, "POST" => :create })[method]
      end
    end
  end
end
