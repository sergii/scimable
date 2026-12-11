# frozen_string_literal: true

module Scimable
  # Validated, immutable list request. Filtering is exact equality only.
  class ListQuery
    MAX_COUNT = 100
    ATTRIBUTES = %i[user_name display_name external_id].freeze
    attr_reader :start_index, :count, :attribute, :value

    def initialize(start_index:, count:, attribute: nil, value: nil)
      unless start_index.instance_of?(Integer) && start_index.positive? && count.instance_of?(Integer) && count.between?(0, MAX_COUNT) &&
          ((attribute.nil? && value.nil?) || (ATTRIBUTES.include?(attribute) && value.is_a?(String) && value.valid_encoding? && value.encoding.ascii_compatible?))
        raise InvalidRequest, "Invalid list query"
      end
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
    attr_reader :resource_type, :start_index, :count, :plan

    def initialize(resource_type:, start_index:, count:, plan:)
      unless %w[User Group].include?(resource_type) && defined?(Protocol::Filter::Evaluator) &&
          plan.instance_of?(Protocol::Filter::Evaluator) && start_index.instance_of?(Integer) &&
          start_index.between?(1, 999_999_999) && count.instance_of?(Integer) && count.between?(0, ListQuery::MAX_COUNT)
        raise InvalidRequest, "Invalid generic filter query"
      end
      @resource_type = resource_type.dup.freeze
      @start_index = start_index
      @count = count
      @plan = plan
      freeze
    end
  end

  # The adapter owns ordering, filtering and total count within the same scope.
  class ListResult
    attr_reader :rows, :total_results

    def initialize(rows:, total_results:)
      unless rows.is_a?(Array) && total_results.instance_of?(Integer) && total_results >= rows.size
        raise ArgumentError, "Invalid list result"
      end
      @rows = rows.dup.freeze
      @total_results = total_results
      freeze
    end

    def validate_for!(query)
      expected = [[total_results - query.start_index + 1, 0].max, query.count].min
      raise TypeError, "Invalid adapter page size" unless rows.size == expected
      self
    end
  end
end
