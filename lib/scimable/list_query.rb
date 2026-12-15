# frozen_string_literal: true

module Scimable
  # Explicit bounded sort contract. Database storage maps these names, never SQL.
  SortOrder = Data.define(:attribute, :direction) do
    def initialize(attribute:, direction:)
      unless %i[id user_name display_name].include?(attribute) && %i[asc desc].include?(direction)
        raise InvalidRequest, "Invalid sort order"
      end
      super
    end
  end

  CursorPosition = Data.define(:after) do
    def initialize(after: nil)
      unless after.nil? || (after.is_a?(String) && /\A[A-Za-z0-9_-][A-Za-z0-9_.~-]{0,255}\z/.match?(after))
        raise InvalidRequest, "Invalid cursor position"
      end
      super(after: after&.dup&.freeze)
    end
  end

  # Validated, immutable list request. Filtering is exact equality only.
  class ListQuery
    MAX_COUNT = 100
    ATTRIBUTES = %i[user_name display_name external_id].freeze
    attr_reader :start_index, :count, :attribute, :value, :sort, :cursor

    def initialize(start_index:, count:, attribute: nil, value: nil, sort: nil, cursor: nil)
      unless start_index.instance_of?(Integer) && start_index.positive? && count.instance_of?(Integer) && count.between?(0, MAX_COUNT) &&
          ((attribute.nil? && value.nil?) || (ATTRIBUTES.include?(attribute) && value.is_a?(String) && value.valid_encoding? && value.encoding.ascii_compatible?))
        raise InvalidRequest, "Invalid list query"
      end
      raise InvalidRequest unless sort.nil? || sort.instance_of?(SortOrder)
      raise InvalidRequest unless cursor.nil? || (cursor.instance_of?(CursorPosition) && sort.nil? && start_index == 1)
      @cursor = cursor
      @sort = sort
      @start_index = start_index
      @count = count
      @attribute = attribute
      @value = value&.dup&.freeze
      freeze
    end

    def matches?(candidate)
      return true unless attribute
      return false unless candidate.is_a?(String) && candidate.valid_encoding?
      attribute == :external_id ? candidate == value : candidate.casecmp?(value) == true
    end
  end

  # Opt-in list contract for a compiler-produced filter. No client-built ASTs.
  # The trusted adapter owns scoped execution, ordering, and count/page consistency.
  class FilterListQuery
    attr_reader :resource_type, :start_index, :count, :plan, :sort, :cursor

    def initialize(resource_type:, start_index:, count:, plan:, sort: nil, cursor: nil)
      unless resource_type.is_a?(String) && /\A[A-Za-z][A-Za-z0-9_-]{0,127}\z/.match?(resource_type) && defined?(Protocol::Filter::Evaluator) &&
          plan.instance_of?(Protocol::Filter::Evaluator) && start_index.instance_of?(Integer) &&
          start_index.between?(1, 999_999_999) && count.instance_of?(Integer) && count.between?(0, ListQuery::MAX_COUNT)
        raise InvalidRequest, "Invalid generic filter query"
      end
      raise InvalidRequest unless sort.nil? || sort.instance_of?(SortOrder)
      raise InvalidRequest unless cursor.nil? || (cursor.instance_of?(CursorPosition) && sort.nil? && start_index == 1)
      @cursor = cursor
      @sort = sort
      @resource_type = resource_type.dup.freeze
      @start_index = start_index
      @count = count
      @plan = plan
      freeze
    end
  end

  # The adapter owns ordering, filtering and total count within the same scope.
  class ListResult
    attr_reader :rows, :total_results, :more

    def initialize(rows:, total_results:, more: nil)
      unless rows.is_a?(Array) && total_results.instance_of?(Integer) && total_results >= rows.size
        raise ArgumentError, "Invalid list result"
      end
      raise ArgumentError unless more.nil? || more.equal?(true) || more.equal?(false)
      @more = more
      @rows = rows.dup.freeze
      @total_results = total_results
      freeze
    end

    def validate_for!(query)
      if query.cursor
        raise TypeError, "Invalid cursor page" unless !more.nil? && rows.size <= query.count && (!more || (query.count.positive? && rows.size == query.count))
        return self
      end
      raise TypeError, "Unexpected cursor page" unless more.nil?
      expected = [[total_results - query.start_index + 1, 0].max, query.count].min
      raise TypeError, "Invalid adapter page size" unless rows.size == expected
      self
    end
  end
end
