# frozen_string_literal: true

require_relative "resource_endpoint"
require_relative "../protocol/custom_resource"

module Scimable
  module Rack
    # Adapter snapshots use canonical string keys, including id and schemas.
    class CustomResourceEndpoint < ResourceEndpoint
      attr_reader :contract

      def initialize(contract:, authentication:, authorize:, adapter:, unit_of_work:, on_error: nil, mutation_journal: nil)
        raise ArgumentError, "Invalid custom resource contract" unless contract.instance_of?(Protocol::CustomResource) && unit_of_work.respond_to?(:call)
        @contract = contract
        super(authentication: authentication, authorize: authorize, adapter: adapter, filter_adapter: adapter,
          patch_adapter: adapter, unit_of_work: unit_of_work, on_error: on_error, mutation_journal: mutation_journal)
        @filter_resource = contract.name
        @filter_compiler = Protocol::Filter::Compiler.new(registry: contract.registry, resource_type: contract.name)
        @patch_engine = Protocol::Patch::Application.new(registry: contract.registry, resource_type: contract.name)
      end

      def discovery_options
        { external_ids: false, generic_filter_adapter: true, generic_patch_adapter: true }.freeze
      end

      private

      def resource_type = contract.name

      def projection_for(query)
        Protocol::AttributeProjection.new(query, core_schema: contract.urn)
      end

      def parse_list_query(query, sort: nil, cursor: nil)
        Protocol::GroupWire.keys(query, %w[startIndex count])
        ListQuery.new(start_index: [Protocol::GroupWire.integer(query.fetch("startIndex", "1")), 1].max,
          count: [[Protocol::GroupWire.integer(query.fetch("count", "100")), 0].max, ListQuery::MAX_COUNT].min)
      end

      def generic_filter_query(query, **options)
        result = super
        reject_meta_filter!(result.plan.expression) if result
        result
      end

      def reject_meta_filter!(node)
        f = Protocol::Filter
        case node
        when f::Logical then node.operands.each { |child| reject_meta_filter!(child) }
        when f::Negation then reject_meta_filter!(node.expression)
        when f::Comparison, f::Presence, f::ValuePath
          f.invalid! if node.path.keys.first == "meta"
        end
      end

      def dispatch_operation(operation, id, query, collection, dispatch, env, principal, shared_transaction: nil)
        projection = projection_for(query)
        query = query.except(*Protocol::AttributeProjection::PARAMETERS) unless %i[list remove].include?(operation)
        case operation
        when :list
          resource_list_response(query, collection, dispatch, principal, projection)
        when :fetch
          Protocol::GroupWire.keys(query, [])
          version_response(200, resource(dispatch.call, collection, expected_id: id), projection, env)
        when :patch
          Protocol::GroupWire.keys(query, [])
          generic_patch_response(id, collection, projection, env, principal, shared_transaction: shared_transaction)
        when :create, :replace
          Protocol::GroupWire.keys(query, [])
          payload = contract.fields(read_body(env), expected_id: id)
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            document = resource(dispatch.call(payload: payload), collection, expected_id: id)
            headers = operation == :create ? { "location" => document.fetch("meta").fetch("location") } : {}
            version_response(operation == :create ? 201 : 200, document, projection, env, headers)
          end
        when :remove
          Protocol::GroupWire.keys(query, [])
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            dispatch.call
            [204, { "cache-control" => "no-store" }, []]
          end
        end
      end

      def resource(row, collection, expected_id: nil)
        unless row.is_a?(Hash) && row["id"].is_a?(String) && row["id"].ascii_only? && ID.match?(row["id"]) &&
            (!expected_id || row["id"] == expected_id)
          raise TypeError, "Invalid adapter snapshot"
        end
        id = row.fetch("id")
        contract.document(id, contract.fields(row.except(:timestamps), expected_id: id)).merge(
          "meta" => { "resourceType" => contract.name, "location" => "#{collection}/#{id}" }.merge(timestamp_metadata(row).transform_keys(&:to_s)))
      rescue Protocol::WireError
        raise TypeError, "Invalid adapter snapshot"
      end
    end
  end
end
