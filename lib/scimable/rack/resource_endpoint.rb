# frozen_string_literal: true

require_relative "http_endpoint"
require_relative "../protocol/search_request"
require_relative "../mutation_transaction"
require_relative "../protocol/filter_evaluator"
require_relative "../protocol/built_in_schemas"
require_relative "../protocol/patch_application"
require_relative "../protocol/version"
require_relative "../protocol/cursor"

module Scimable
  module Rack
    # Explicitly mounted Rack endpoint. No engine, global configuration or storage.
    # Collaborators must be thread-safe and enforce scoped persistence.
    class ResourceEndpoint < HttpEndpoint
      ID = /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/

      def initialize(authentication:, authorize:, adapter:, on_error: nil, unit_of_work: nil, filter_adapter: nil, patch_adapter: nil, mutation_journal: nil, versioned: false, sorting: false, cursor_codec: nil)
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
        @authorize = authorize
        unless mutation_journal.nil? || (mutation_journal.respond_to?(:call) && unit_of_work.respond_to?(:call))
          raise ArgumentError, "Mutation journal requires a unit of work"
        end
        unless [versioned, sorting].all? { |v| v.equal?(true) || v.equal?(false) } && (!versioned || unit_of_work.respond_to?(:call))
          raise ArgumentError, "Invalid scale configuration"
        end
        raise ArgumentError unless cursor_codec.nil? || cursor_codec.instance_of?(Protocol::Cursor)
        @cursor_codec = cursor_codec
        @versioned, @sorting = versioned, sorting
        @mutation_journal = mutation_journal
        @transactional = unit_of_work.respond_to?(:call)
        @unit_of_work = unit_of_work
        @mutation_transaction = MutationTransaction.new(unit_of_work)
        @gateway = Provisioning.new(authorize: authorize, adapter: adapter)
      end

      def bulk_ready? = @transactional
      def shares_transaction?(owner) = @transactional && @unit_of_work == owner

      # trusted_principal is a Ruby-only internal seam used by BulkEndpoint.
      # It is never sourced from a Rack env key, header, or payload.
      def call(env, trusted_principal: nil, shared_transaction: nil)
        stage = :authentication
        principal = trusted_principal || authenticate(env["HTTP_AUTHORIZATION"])
        raise Unauthorized unless principal.instance_of?(AuthenticatedPrincipal)
        raise TypeError, "Invalid shared transaction" if shared_transaction && !shared_transaction.instance_of?(MutationTransaction::Shared)
        shared_transaction&.validate!(@unit_of_work, principal)
        stage = :routing
        path = env.fetch("PATH_INFO", "")
        search = path == "/.search"
        if search
          return error(405, "Method not allowed", headers: { "allow" => "POST" }) unless env["REQUEST_METHOD"] == "POST"
          id = nil
          operation = :list
          query = search_query(env, sort: @sorting, cursor: !@cursor_codec.nil?)
        else
          id = path.delete_prefix("/") unless ["", "/"].include?(path)
          return error(404, "Resource not found") if id && (!id.ascii_only? || !ID.match?(id))
          operation = route(env["REQUEST_METHOD"], id)
          return error(405, "Method not allowed", headers: { "allow" => id ? "GET, PUT, PATCH, DELETE" : "GET, POST" }) unless operation
          query = parse_query(env.fetch("QUERY_STRING", ""))
        end
        if env.key?("HTTP_IF_MATCH") && (!@versioned || !%i[replace patch remove].include?(operation))
          raise InvalidRequest, "Unsupported If-Match"
        end
        if env.key?("HTTP_IF_NONE_MATCH") && (!@versioned || operation != :fetch)
          raise InvalidRequest, "Unsupported If-None-Match"
        end
        collection = env.fetch("SCRIPT_NAME", "").delete_suffix("/")
        dispatch = dispatcher(principal, operation, id, env: env, collection: collection)

        stage = :resource_operation
        dispatch_operation(operation, id, query, collection, dispatch, env, principal, shared_transaction: shared_transaction)
      rescue Unauthorized
        error(401, "Provisioning authentication required", headers: { "www-authenticate" => 'Bearer realm="scim"' })
      rescue RateLimited
        error(429, "Provisioning rate limit exceeded")
      rescue Forbidden
        error(403, "Provisioning operation denied")
      rescue PreconditionFailed
        error(412, "Resource version does not match")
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

      def timestamp_metadata(row)
        return {} unless row.key?(:timestamps)
        values = row.fetch(:timestamps)
        unless values.is_a?(Hash) && values.keys.sort == %i[created lastModified].sort &&
            values.values.all? { |value| Protocol::ValueValidator.date_time?(value) }
          raise TypeError, "Invalid adapter timestamps"
        end
        values
      end

      def generic_patch_response(id, collection, projection, env, principal, shared_transaction: nil)
        echoed_group_id = id if resource_type == :group && principal.compatibility_profile == :okta
        mutation = @patch_engine.prepare(raw: read_raw_body(env), echoed_group_id: echoed_group_id)
        payload = { mutation: mutation }.freeze
        mutation_response(principal, :patch, id, shared_transaction: shared_transaction) do
          row = @patch_gateway.call_authenticated(principal: principal, operation: :patch, resource_id: id, payload: payload) do
            check_precondition(principal, id, env, collection) if env.key?("HTTP_IF_MATCH")
          end
          version_response(200, resource(row, collection, expected_id: id), projection, env)
        end
      end

      def generic_filter_query(query, sort: nil, cursor: nil)
        return unless @filter_compiler && query.key?("filter")
        Protocol::GroupWire.keys(query, %w[startIndex count filter])
        start = [Protocol::GroupWire.integer(query.fetch("startIndex", "1")), 1].max
        count = [[Protocol::GroupWire.integer(query.fetch("count", "100")), 0].max, ListQuery::MAX_COUNT].min
        FilterListQuery.new(resource_type: @filter_resource, start_index: start, count: count,
          plan: @filter_compiler.compile(query.fetch("filter")), sort: sort, cursor: cursor)
      end

      def mutation_response(principal, operation, id, shared_transaction: nil, &work)
        journaled = -> do
          response = work.call
          if @mutation_journal
            # Persist metadata inside the same transaction, before commit.
            unless @mutation_journal.call(principal: principal, resource_type: resource_type, operation: operation, resource_id: id, response: response).equal?(true)
              raise TypeError, "Mutation journal rejected write"
            end
          end
          response
        end
        if shared_transaction
          shared_transaction.validate!(@unit_of_work, principal)
          journaled.call
        else
          @mutation_transaction.call(scope: principal.scope, resource_type: resource_type,
            operation: operation, resource_id: id, &journaled)
        end
      end

      def resource_list_response(query, collection, dispatch, principal, projection)
        cursor = nil
        context = nil
        if query.key?("cursor")
          raise InvalidRequest unless @cursor_codec && !query.key?("startIndex") && !query.key?("sortBy") && !query.key?("sortOrder")
          token = query.delete("cursor")
          count = Protocol::GroupWire.integer(query.fetch("count", ListQuery::MAX_COUNT.to_s))
          Protocol::GroupWire.fail_wire("Invalid cursor count", "invalidCount") unless count <= ListQuery::MAX_COUNT
          context = [principal.scope.tenant_key, principal.scope.directory_key, principal.actor_ref, principal.compatibility_profile.to_s,
            collection, query.sort]
          after = token.empty? ? nil : @cursor_codec.read(token, context: context)
          cursor = CursorPosition.new(after: after)
        end
        query = query.except(*Protocol::AttributeProjection::PARAMETERS)
        sort = sort_order(query)
        list_query = generic_filter_query(query, sort: sort, cursor: cursor) || parse_list_query(query, sort: sort, cursor: cursor)
        rows, total, more = collection_page(list_query, collection, dispatch)
        return list_response(rows, list_query.start_index, total) { |row| projection.call(row) } unless cursor
        document = { schemas: [Protocol::GroupWire::LIST], totalResults: total, itemsPerPage: rows.size,
          Resources: rows.map { |row| projection.call(row) } }
        if more
          last = rows.last
          document[:nextCursor] = @cursor_codec.issue(context: context, after: last.fetch("id") { last.fetch(:id) })
        end
        json(200, document)
      end

      def sort_order(query)
        return nil unless query.key?("sortBy") || query.key?("sortOrder")
        raise InvalidRequest unless @sorting && query.key?("sortBy")
        names = { "id" => :id, (resource_type == :user ? "username" : "displayname") => (resource_type == :user ? :user_name : :display_name) }
        field = names[query.delete("sortBy").downcase]
        direction = { "ascending" => :asc, "descending" => :desc }[query.delete("sortOrder")&.downcase || "ascending"]
        SortOrder.new(attribute: field, direction: direction)
      end

      # The host must hold its actual write lock from this read until commit.
      # Read and mutation authorization are both required; no version oracle.
      def check_precondition(principal, id, env, collection)
        row = @gateway.call_authenticated(principal: principal, operation: :fetch, resource_id: id)
        _, tag = Protocol::Version.document(resource(row, collection, expected_id: id))
        raise PreconditionFailed unless Protocol::Version.matches?(env.fetch("HTTP_IF_MATCH"), tag)
      end

      def version_response(status, document, projection, env, headers = {})
        return json(status, projection.call(document), headers) unless @versioned
        full, tag = Protocol::Version.document(document)
        projected = projection.call(full)
        if projected == full
          headers = headers.merge("etag" => tag)
          if status == 200 && env["REQUEST_METHOD"] == "GET" && env.key?("HTTP_IF_NONE_MATCH") &&
              Protocol::Version.matches?(env.fetch("HTTP_IF_NONE_MATCH"), tag, weak: true)
            return [304, { "cache-control" => "no-store", "etag" => tag }, []]
          end
        elsif env.key?("HTTP_IF_NONE_MATCH")
          raise InvalidRequest, "Conditional projected GET is unsupported"
        end
        json(status, projected, headers)
      end

      def dispatcher(principal, operation, id, env: nil, collection: nil)
        ->(**arguments) do
          generic = arguments[:query].instance_of?(FilterListQuery)
          gateway = generic ? @filter_gateway : @gateway
          raise InvalidRequest unless gateway
          gateway.call_authenticated(principal: principal, operation: operation, resource_id: id, **arguments) do
            check_precondition(principal, id, env, collection) if env&.key?("HTTP_IF_MATCH")
          end
        end
      end

      def collection_page(query, collection, dispatch)
        result = dispatch.call(query: query)
        raise TypeError, "Invalid adapter collection" unless result.instance_of?(ListResult)
        result.validate_for!(query)
        rows = result.rows.map { |row| resource(row, collection) }
        rows = rows.map { |row| Protocol::Version.document(row).first } if @versioned
        ids = rows.map { |row| row.fetch(row.key?("id") ? "id" : :id) }
        raise TypeError, "Duplicate adapter resource" unless ids.uniq.size == ids.size
        if query.instance_of?(FilterListQuery)
          unless rows.all? { |row| query.plan.match?(JSON.parse(JSON.generate(row))) }
            raise TypeError, "Adapter returned nonmatching resource"
          end
        elsif query.attribute && !rows.all? { |row| query.matches?(filter_value(row, query.attribute)) }
          raise TypeError, "Adapter returned nonmatching resource"
        end
        if query.respond_to?(:sort) && query.sort
          field = { id: "id", user_name: "userName", display_name: "displayName" }.fetch(query.sort.attribute)
          keys = rows.map do |row|
            value = row.fetch(field) { row.fetch(field.to_sym) }
            [field == "id" ? value : value.downcase(:fold), row.fetch("id") { row.fetch(:id) }]
          end
          expected = keys.sort { |a,b| (query.sort.direction == :asc ? a[0] <=> b[0] : b[0] <=> a[0]).nonzero? || (a[1] <=> b[1]) }
          raise TypeError, "Invalid adapter sort order" unless keys == expected
        end
        if query.cursor
          raise TypeError, "Invalid keyset page" unless ids == ids.sort && (query.cursor.after.nil? || ids.all? { |id| id > query.cursor.after })
        end
        [rows, result.total_results, result.more]
      end

      def route(method, id)
        (id ? { "GET" => :fetch, "PUT" => :replace, "PATCH" => :patch, "DELETE" => :remove } :
          { "GET" => :list, "POST" => :create })[method]
      end
    end
  end
end
