# frozen_string_literal: true

require_relative "../../scimable"
require_relative "../user_data"

module Scimable
  module Testing
    # Test migration helper only. Real adapters must implement native keys.
    class WireUserAdapter
      def initialize(adapter)
        @adapter = adapter
      end

      def call(operation:, payload:, **arguments)
        legacy_payload = case operation
        when :create, :replace then UserData.to_wire(payload)
        when :patch then UserData.patch_to_wire(payload)
        else payload
        end
        result = @adapter.call(operation: operation, payload: legacy_payload, **arguments)
        case operation
        when :list
          return result unless result.instance_of?(ListResult)
          ListResult.new(rows: result.rows.map { |row| UserData.from_wire(row) }, total_results: result.total_results)
        when :remove then result
        else UserData.from_wire(result)
        end
      end
    end
  end
end
