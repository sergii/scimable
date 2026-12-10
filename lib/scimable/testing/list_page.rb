# frozen_string_literal: true

require_relative "../../scimable"

module Scimable
  module Testing
    # In-memory reference for synthetic hosts only, never a database adapter.
    module ListPage
      module_function

      def call(query, rows)
        raise ArgumentError, "ListQuery required" unless query.instance_of?(ListQuery)
        selected = query.attribute ? rows.select { |row| query.matches?(yield(row, query.attribute)) } : rows
        ListResult.new(rows: selected.slice(query.start_index - 1, query.count) || [], total_results: selected.size)
      end

      def users(query, rows)
        call(query, rows) { |row, attribute| row[{ user_name: "userName", external_id: "externalId" }.fetch(attribute)] }
      end

      def groups(query, rows)
        call(query, rows) { |row, attribute| row[attribute] }
      end
    end
  end
end
