# frozen_string_literal: true

require_relative "resource_endpoint"

module Scimable
  module Rack
    # Explicitly mounted Rack endpoint. No engine, global configuration or storage.
    # Collaborators must be thread-safe and enforce scoped persistence.
    class GroupsEndpoint < ResourceEndpoint
      Wire = Protocol::GroupWire
      def initialize(authentication:, authorize:, adapter:, on_error: nil, unit_of_work: nil, external_ids: false, filter_adapter: nil, patch_adapter: nil, mutation_journal: nil, versioned: false, sorting: false, cursor_codec: nil)
        raise ArgumentError, "Invalid Groups endpoint configuration" unless external_ids.equal?(true) || external_ids.equal?(false)
        super(authentication: authentication, authorize: authorize, adapter: adapter, on_error: on_error, unit_of_work: unit_of_work, filter_adapter: filter_adapter, patch_adapter: patch_adapter, mutation_journal: mutation_journal, versioned: versioned, sorting: sorting, cursor_codec: cursor_codec)
        @external_ids = external_ids
        configure_protocol("Group", discovery_options)
      end

      def discovery_options
        { external_ids: @external_ids, generic_filter_adapter: !@filter_gateway.nil?, generic_patch_adapter: !@patch_gateway.nil?, versioned: @versioned, sorting: @sorting, cursor_timeout: @cursor_codec&.ttl }.freeze
      end

      private

      def resource_type = :group

      def dispatch_operation(operation, id, query, collection, dispatch, env, principal, shared_transaction: nil)
        projection = projection_for(query)
        query = query.except(*Protocol::AttributeProjection::PARAMETERS) unless %i[list remove].include?(operation)
        case operation
        when :list
          resource_list_response(query, collection, dispatch, principal, projection)
        when :fetch
          Wire.keys(query, [])
          version_response(200, resource(dispatch.call, collection, expected_id: id), projection, env)
        when :create, :replace, :patch
          Wire.keys(query, [])
          if operation == :patch && @patch_engine
            return generic_patch_response(id, collection, projection, env, principal, shared_transaction: shared_transaction)
          end
          body = read_body(env)
          payload = if operation == :patch
            Wire.patch(body, external_ids: @external_ids, expected_id: id)
          else
            Wire.replacement(body, external_ids: @external_ids, expected_id: id)
          end
          validate_payload(payload)
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            document = resource(dispatch.call(payload: payload), collection, expected_id: id)
            headers = operation == :create ? { "location" => document.fetch(:meta).fetch(:location) } : {}
            version_response(operation == :create ? 201 : 200, document, projection, env, headers)
          end
        when :remove
          Wire.keys(query, [])
          mutation_response(principal, operation, id, shared_transaction: shared_transaction) do
            dispatch.call
            [204, { "cache-control" => "no-store" }, []]
          end
        end
      end

      def projection_for(query)
        Protocol::AttributeProjection.new(query, core_schema: Wire::GROUP)
      end

      def parse_list_query(query, sort: nil, cursor: nil)
        start, count, filter = Wire.list_query(query, external_ids: @external_ids)
        attribute, value = filter if filter
        ListQuery.new(start_index: start, count: count, attribute: attribute && { "displayname" => :display_name, "externalid" => :external_id }.fetch(attribute), value: value, sort: sort, cursor: cursor)
      end

      def filter_value(row, attribute)
        field = { display_name: :displayName, external_id: :externalId }.fetch(attribute)
        row.fetch(field) { row[field.to_s] }
      end

      def valid_id?(value)
        value.is_a?(String) && value.ascii_only? && ID.match?(value)
      end

      def valid_label?(value)
        value.is_a?(String) && value.encoding.ascii_compatible? && value.valid_encoding? &&
          value.bytesize <= 1024 && !value.strip.empty? && !value.match?(/[[:cntrl:]]/)
      end

      def valid_change?(change)
        (!change.key?(:display_name) || valid_label?(change[:display_name])) &&
          (!change.key?(:external_id) || change[:external_id].nil? || valid_label?(change[:external_id])) &&
          %i[member_ids add remove].all? do |key|
            !change.key?(key) || (change[key].is_a?(Array) && change[key].all? { |id| valid_id?(id) })
          end
      end

      def validate_payload(payload)
        changes = payload.fetch(:operations, [payload])
        unless changes.all? { |change| valid_change?(change) }
          Wire.fail_wire("Invalid group attributes", "invalidValue")
        end
      end

      def validate_row(row, expected_id: nil)
        unless row.is_a?(Hash) && valid_id?(row[:id]) && (!expected_id || expected_id == row[:id]) &&
            valid_label?(row[:display_name]) && row[:member_ids].is_a?(Array) &&
            row[:member_ids].all? { |id| valid_id?(id) } && row[:member_ids].uniq.size == row[:member_ids].size &&
            (!@external_ids || row[:external_id].nil? || valid_label?(row[:external_id]))
          raise TypeError, "Invalid adapter snapshot"
        end
      end

      def resource(row, collection, expected_id: nil, exclude: false)
        validate_row(row, expected_id: expected_id)
        row = row.except(:external_id) unless @external_ids
        doc = Wire.resource(row, exclude_members: exclude, collection_path: collection)
        doc[:meta] = doc.fetch(:meta).merge(timestamp_metadata(row))
        doc
      end

    end
  end
end
