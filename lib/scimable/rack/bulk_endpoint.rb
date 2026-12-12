# frozen_string_literal: true

require 'stringio'
require_relative 'http_endpoint'

module Scimable
  module Rack
    # Experimental bounded Bulk profile. One authentication and independently
    # committed subrequests; never one transaction or automatic retry for a job.
    class BulkEndpoint < HttpEndpoint
      REQUEST = 'urn:ietf:params:scim:api:messages:2.0:BulkRequest'
      RESPONSE = 'urn:ietf:params:scim:api:messages:2.0:BulkResponse'
      MAX_OPERATIONS = 20
      BULK_ID = /\A[A-Za-z0-9_-]{1,64}\z/
      PATH = /\A\/(Users|Groups)(?:\/([A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}|bulkId:[A-Za-z0-9_-]{1,64}))?\z/
      Operation = Data.define(:method, :path, :kind, :id, :bulk_id, :version, :data, :refs)

      def initialize(authentication:, routes:, authorize:, on_error: nil, cycle_unit_of_work: nil)
        raise ArgumentError unless authorize.respond_to?(:call) && routes.values.all?(&:bulk_ready?)
        raise ArgumentError unless cycle_unit_of_work.nil? || cycle_unit_of_work.respond_to?(:call)
        @cycle_owner = cycle_unit_of_work
        @authentication, @routes, @authorize = authentication, routes, authorize
        configure_error_reporter(on_error)
      end

      def call(env)
        principal = authenticate(env['HTTP_AUTHORIZATION'])
        raise Forbidden unless @authorize.call(principal: principal).equal?(true)
        return error(405, 'Method not allowed', headers: { 'allow' => 'POST' }) unless env['REQUEST_METHOD'] == 'POST'
        Protocol::GroupWire.keys(parse_query(env.fetch('QUERY_STRING', '')), [])
        raise InvalidRequest if env.key?('HTTP_IF_MATCH') || env.key?('HTTP_IF_NONE_MATCH')
        operations, limit = parse(read_body(env))
        root = env.fetch('SCRIPT_NAME', '').delete_suffix('/')
        json(200, { schemas: [RESPONSE], Operations: execute(operations, limit, principal, root) })
      rescue Unauthorized
        error(401, 'Provisioning authentication required', headers: { 'www-authenticate' => 'Bearer realm="scim"' })
      rescue Forbidden
        error(403, 'Bulk operation denied')
      rescue RateLimited
        error(429, 'Provisioning rate limit exceeded')
      rescue Protocol::WireError => exception
        error(400, 'Invalid bulk request', type: exception.scim_type)
      rescue InvalidRequest
        error(400, 'Invalid bulk request', type: 'invalidValue')
      rescue StandardError => exception
        report_error(exception, resource_type: :application, operation: nil, stage: :bulk)
        error(500, 'Internal provisioning error')
      end

      private

      def parse(document)
        Protocol::GroupWire.keys(document, %w[schemas Operations failOnErrors])
        invalid! unless document['schemas'] == [REQUEST]
        rows = document['Operations']
        invalid! unless rows.is_a?(Array) && rows.size.between?(1, MAX_OPERATIONS)
        limit = document.fetch('failOnErrors', MAX_OPERATIONS + 1)
        invalid! unless limit.instance_of?(Integer) && limit.between?(1, 1_000_000)
        seen = {}
        ops = rows.map do |row|
          Protocol::GroupWire.keys(row, %w[method path bulkId version data])
          method, path, bulk_id, version, data = row.values_at('method', 'path', 'bulkId', 'version', 'data')
          match = path.is_a?(String) && PATH.match(path)
          invalid! unless match && %w[POST PUT PATCH DELETE].include?(method)
          kind, id = match.captures
          invalid! unless @routes.key?('/' + kind) && (method == 'POST' ? id.nil? : !id.nil?)
          if method == 'POST'
            invalid! if row.key?('version')
            if row.key?('bulkId')
              invalid! unless bulk_id.is_a?(String) && BULK_ID.match?(bulk_id) && !seen[bulk_id]
              seen[bulk_id] = true
            end
          else
            invalid! if row.key?('bulkId')
          end
          invalid! unless method == 'DELETE' ? !row.key?('data') : data.is_a?(Hash)
          invalid! if row.key?('version') && (!version.is_a?(String) || version.bytesize > 4096)
          refs = []
          refs << [nil, id.delete_prefix('bulkId:'), kind] if id&.start_with?('bulkId:')
          references(data, kind, method).each { |entry| refs << entry } if data
          Operation.new(method, path, kind, id, bulk_id, version, data, refs.freeze)
        end
        [ops, limit]
      end

      def invalid!
        raise Protocol::WireError.new('Invalid bulk request', scim_type: 'invalidSyntax')
      end

      # Only known reference locations; never replace arbitrary strings or
      # interpolate a bulkId into a filter expression or a URL.
      def references(data, kind, method)
        refs = []
        member_values = ->(value, prefix) do
          if value.is_a?(Array)
            value.each_with_index { |member, i| add_ref(refs, member['value'], prefix + [i, 'value'], 'Users') if member.is_a?(Hash) }
          end
        end
        extension = Protocol::EnterpriseUserAttributes::URN
        root_values = ->(object, prefix) do
          next unless object.is_a?(Hash)
          if kind == 'Groups'
            member_values.call(object['members'], prefix + ['members'])
          elsif object[extension].is_a?(Hash) && object[extension]['manager'].is_a?(Hash)
            add_ref(refs, object[extension]['manager']['value'], prefix + [extension, 'manager', 'value'], 'Users')
          end
        end
        if method == 'PATCH' && data['Operations'].is_a?(Array)
          data['Operations'].each_with_index do |op, i|
            next unless op.is_a?(Hash)
            prefix = ['Operations', i, 'value']
            value = op['value']
            path = op['path']
            if path.nil?
              root_values.call(value, prefix)
            elsif kind == 'Groups' && path == 'members'
              member_values.call(value, prefix)
            elsif kind == 'Users' && path == "#{extension}:manager" && value.is_a?(Hash)
              add_ref(refs, value['value'], prefix + ['value'], 'Users')
            elsif kind == 'Users' && path == "#{extension}:manager.value"
              add_ref(refs, value, prefix, 'Users')
            end
          end
        else
          root_values.call(data, [])
        end
        refs
      end

      def add_ref(refs, value, path, kind)
        return unless value.is_a?(String) && value.start_with?('bulkId:')
        id = value.delete_prefix('bulkId:')
        invalid! unless BULK_ID.match?(id)
        refs << [path, id, kind]
      end

      def execute(operations, limit, principal, root)
        definitions = operations.each_with_index.filter_map { |op, i| [op.bulk_id, i] if op.bulk_id }.to_h
        results, resolved = {}, {}
        pending = operations.each_index.to_a
        errors = 0
        until pending.empty? || errors >= limit
          # Stable order among operations whose dependencies are resolved.
          index = pending.find { |i| operations[i].refs.none? { |_, dep, _| definitions.key?(dep) && pending.include?(definitions[dep]) } }
          if index.nil? && @cycle_owner
            component = closed_component(pending, operations, definitions)
            if component && cycle_supported?(component, operations, definitions, resolved)
              completed = resolve_cycle(component, operations, principal, root, resolved)
              completed.each do |i, result|
                results[i] = result
                pending.delete(i)
                errors += 1 if result.fetch(:status).to_i >= 400
              end
              next
            end
          end
          if index.nil?
            # No progress is possible without a supported two-phase host strategy. Do
            # not create incomplete resources or silently rewrite cycles.
            index = pending.first
            result = failure(operations[index], 409, 'Circular or unresolved bulk dependency', root)
          else
            op = operations[index]
            if op.refs.any? { |_, dep, kind| !resolved.key?(dep) || resolved[dep][0] != kind }
              result = failure(op, 400, 'Unresolved or invalid bulk reference', root)
            else
              result = dispatch(op, principal, root, resolved)
              if op.bulk_id && result[:status] == '201'
                resolved[op.bulk_id] = [op.kind, result.fetch(:location).split('/').last]
              end
            end
          end
          results[index] = result
          pending.delete(index)
          errors += 1 if result.fetch(:status).to_i >= 400
        end
        results.sort_by(&:first).map(&:last)
      end

      # Select a strongly connected component with no unresolved dependency
      # outside the component. Bounded by MAX_OPERATIONS, no recursion needed.
      def closed_component(pending, operations, definitions)
        edges = pending.to_h do |i|
          [i, operations[i].refs.filter_map { |_, dep, _| definitions[dep] if pending.include?(definitions[dep]) }]
        end
        reachable = pending.to_h do |i|
          visited, queue = [i], edges.fetch(i).dup
          until queue.empty?
            j = queue.shift
            next if visited.include?(j)
            visited << j
            queue.concat(edges.fetch(j))
          end
          [i, visited]
        end
        pending.each do |i|
          component = pending.select { |j| reachable[i].include?(j) && reachable[j].include?(i) }
          next unless component.size > 1 || edges[i].include?(i)
          return component if component.all? { |j| (edges[j] - component).empty? }
        end
        nil
      end

      def cycle_supported?(component, operations, definitions, resolved)
        urn = Protocol::EnterpriseUserAttributes::URN
        component.all? do |i|
          op = operations[i]
          op.method == 'POST' && op.kind == 'Users' && op.bulk_id &&
            @routes.fetch('/Users').shares_transaction?(@cycle_owner) &&
            @routes.fetch('/Users').discovery_options.fetch(:enterprise_attributes) &&
            op.refs.all? do |path, dep, kind|
              kind == 'Users' && path == [urn, 'manager', 'value'] &&
                (component.include?(definitions[dep]) || resolved[dep]&.first == kind)
            end
        end
      end

      class CycleRejected < StandardError; end

      def resolve_cycle(component, operations, principal, root, resolved)
        urn = Protocol::EnterpriseUserAttributes::URN
        staged = resolved.dup
        outcomes = {}
        final = MutationTransaction::Shared.run(owner: @cycle_owner, principal: principal) do |lease|
          component.each do |i|
            op = operations[i]
            data = JSON.parse(JSON.generate(op.data))
            extension = data.fetch(urn)
            raise CycleRejected unless extension.is_a?(Hash) && extension.keys.count { |key| key.casecmp?('manager') } == 1
            manager = extension.delete('manager')
            # Preserve all other attributes and validate manager in phase two.
            raise CycleRejected unless manager.is_a?(Hash) && manager.keys == ['value']
            result = dispatch(op.with(data: data, refs: []), principal, root, staged, shared_transaction: lease)
            raise CycleRejected unless result[:status] == '201'
            id = result.fetch(:location).split('/').last
            raise CycleRejected unless ResourceEndpoint::ID.match?(id) && !staged.values.include?(['Users', id])
            staged[op.bulk_id] = ['Users', id]
            outcomes[i] = result
          end
          component.each do |i|
            op = operations[i]
            id = staged.fetch(op.bulk_id).last
            _, dep, _ = op.refs.fetch(0)
            target = staged.fetch(dep).last
            final_create = JSON.parse(JSON.generate(op.data))
            final_create.fetch(urn).fetch('manager')['value'] = target
            @routes.fetch('/Users').authorize_cycle_create!(principal: principal, data: final_create,
              collection: root + '/Users', shared_transaction: lease)
            data = { 'schemas' => [Protocol::GroupWire::PATCH], 'Operations' => [
              { 'op' => 'replace', 'path' => "#{urn}:manager", 'value' => { 'value' => target } }
            ] }
            patch = Operation.new('PATCH', "/Users/#{id}", 'Users', id, nil, nil, data, [])
            result = dispatch(patch, principal, root, staged, shared_transaction: lease,
              expected_manager: target)
            raise CycleRejected unless result[:status] == '200'
            outcomes[i][:version] = result[:version] if result.key?(:version)
          end
          # Serialize before commit, including both phases' final result metadata.
          JSON.generate(outcomes)
          outcomes
        end
        resolved.replace(staged)
        final
      rescue CycleRejected, Conflict, Forbidden, InvalidRequest, NotFound, Protocol::WireError
        component.to_h { |i| [i, failure(operations[i], 409, 'Circular bulk dependency could not be committed', root)] }
      end

      def dispatch(op, principal, root, resolved, shared_transaction: nil, expected_manager: nil)
        data = JSON.parse(JSON.generate(op.data)) if op.data
        id = op.id
        op.refs.each do |path, dep, _|
          value = resolved.fetch(dep).last
          if path.nil?
            id = value
          else
            parent = path[0...-1].reduce(data) { |object, key| object.fetch(key) }
            parent[path.last] = value
          end
        end
        collection = root + '/' + op.kind
        env = { 'SCRIPT_NAME' => collection, 'PATH_INFO' => id ? '/' + id : '/', 'REQUEST_METHOD' => op.method,
          'QUERY_STRING' => '', 'CONTENT_TYPE' => 'application/scim+json', 'rack.input' => StringIO.new(data ? JSON.generate(data) : '') }
        env['HTTP_IF_MATCH'] = op.version if op.version
        status, headers, body = @routes.fetch('/' + op.kind).call(env, trusted_principal: principal, shared_transaction: shared_transaction)
        if expected_manager && status == 200
          document = JSON.parse(body.fetch(0))
          raise CycleRejected unless document.dig(Protocol::EnterpriseUserAttributes::URN, "manager", "value") == expected_manager
        end
        result = { method: op.method, status: status.to_s }
        result[:bulkId] = op.bulk_id if op.bulk_id
        location = op.method == 'POST' ? headers['location'] : collection + '/' + id
        result[:location] = location if location
        result[:version] = headers['etag'] if headers['etag']
        result[:response] = JSON.parse(body.fetch(0)) if status >= 400
        result
      end

      def failure(op, status, detail, root)
        result = { method: op.method, status: status.to_s, response: JSON.parse(error(status, detail)[2].first) }
        result[:bulkId] = op.bulk_id if op.bulk_id
        result[:location] = root + op.path unless op.method == 'POST' || op.id&.start_with?('bulkId:')
        result
      end
    end
  end
end
