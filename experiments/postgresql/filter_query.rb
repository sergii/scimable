# frozen_string_literal: true

require "scimable/protocol"
require_relative "transaction"

# Reference-only storage compiler for the existing relational lab schema.
# No untrusted identifiers, SQL fragments, scope keys or caller-built ASTs.
class PostgresReferenceFilterQuery
  Filter = Scimable::Protocol::Filter
  Page = Data.define(:ids, :total_results)
  TABLES = { "User" => "users", "Group" => "groups" }.freeze
  OPERATORS = { eq: "=", ne: "<>", gt: ">", ge: ">=", lt: "<", le: "<=" }.freeze
  COLUMNS = { "User" => { ["id"].freeze => ["r.id", "string"].freeze,
    ["userName"].freeze => ["r.name_key", "string"].freeze, ["active"].freeze => ["r.active", "boolean"].freeze }.freeze,
    "Group" => { ["id"].freeze => ["r.id", "string"].freeze,
      ["displayName"].freeze => ["r.name_key", "string"].freeze }.freeze }.freeze

  def initialize(transaction:, resource_type:)
    @transaction = transaction
    @table = TABLES.fetch(resource_type)
    @resource_type = resource_type
    registry = Scimable::Protocol::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: false,
      enterprise_attributes: false, groups_path: nil }, groups: { external_ids: false })
    @compiler = Filter::Compiler.new(registry: registry, resource_type: resource_type)
    freeze
  end

  def page(scope:, filter:, start_index: 1, count: 100)
    execute_page(scope: scope, plan: @compiler.compile(filter), start_index: start_index, count: count)
  end

  # Trusted Rack integration seam: use the exact schema-bound plan supplied by
  # the endpoint. Never accept a client-constructed expression or SQL fragment.
  def page_for(scope:, query:)
    unless query.instance_of?(Scimable::FilterListQuery) && query.resource_type == @resource_type
      raise Scimable::InvalidRequest, "Invalid filter query"
    end
    execute_page(scope: scope, plan: query.plan, start_index: query.start_index, count: query.count)
  end

  private

  def execute_page(scope:, plan:, start_index:, count:)
    raise Scimable::InvalidScope unless scope.instance_of?(Scimable::Scope)
    unless start_index.instance_of?(Integer) && start_index.between?(1, 2_147_483_647) &&
        count.instance_of?(Integer) && count.between?(0, 100)
      raise Scimable::InvalidRequest, "Invalid filter page"
    end
    builder = SQL.new(@resource_type, [scope.tenant_key, scope.directory_key])
    predicate = builder.compile(plan.expression)
    from = "FROM scim_lab.#{@table} r WHERE r.tenant=$1 AND r.directory=$2 AND (#{predicate})"
    @transaction.with_connection(scope: scope, read_only: true) do |db, _keys|
      # Bound wall time on both count and page queries. This is not a global query budget.
      db.exec("SET LOCAL statement_timeout = '2s'")
      total = db.exec_params("SELECT count(*) #{from}", builder.params).first.fetch("count").to_i
      ids = if count.zero? || start_index > total
        []
      else
        offset = builder.params.size + 1
        db.exec_params("SELECT r.id #{from} ORDER BY r.id LIMIT $#{offset}::int OFFSET $#{offset + 1}::int",
          builder.params + [count, start_index - 1]).map { |row| row.fetch("id").freeze }
      end
      Page.new(ids.freeze, total)
    end
  end

  class SQL
    attr_reader :params

    def initialize(resource_type, params)
      @resource_type = resource_type
      @params = params.dup
    end

    def compile(node, member: false)
      case node
      when Filter::Logical
        joiner = node.operator == :and ? " AND " : " OR "
        "(#{node.operands.map { |child| compile(child, member: member) }.join(joiner)})"
      when Filter::Negation then "NOT (#{compile(node.expression, member: member)})"
      when Filter::ValuePath
        unsupported! unless !member && group_members?(node.path, ["members"])
        exists(compile(node.expression, member: true))
      when Filter::Presence
        if !member && group_members?(node.path, ["members"])
          exists("TRUE")
        elsif !member && group_members?(node.path, %w[members value])
          exists(presence("m.user_id", "string"))
        else
          presence(*column(node.path, member))
        end
      when Filter::Comparison
        if !member && group_members?(node.path, %w[members value])
          if node.literal.nil?
            node.operator == :eq ? "NOT (#{exists('TRUE')})" : exists("TRUE")
          else
            exists(compare("m.user_id", "string", node.operator, node.literal))
          end
        else
          name, type = column(node.path, member)
          compare(name, type, node.operator, node.literal)
        end
      else unsupported!
      end
    end

    private

    def unsupported!
      raise Scimable::Protocol::WireError.new("Filter unsupported by reference storage", scim_type: "invalidFilter")
    end

    def group_members?(access, keys)
      @resource_type == "Group" && access.keys == keys
    end

    def column(access, member)
      return ["m.user_id", "string"] if member && access.keys == ["value"]
      unsupported! if member
      COLUMNS.fetch(@resource_type).fetch(access.keys) { unsupported! }
    end

    def exists(condition)
      "EXISTS (SELECT 1 FROM scim_lab.memberships m WHERE m.tenant=r.tenant AND m.directory=r.directory AND m.group_id=r.id AND (#{condition}))"
    end

    def presence(column, type)
      type == "string" ? "(#{column} IS NOT NULL AND #{column} <> '')" : "#{column} IS NOT NULL"
    end

    def compare(column, type, operator, value)
      return "#{column} IS #{operator == :eq ? '' : 'NOT '}NULL" if value.nil?
      # PostgreSQL text cannot represent U+0000. Reject instead of changing semantics.
      unsupported! if value.is_a?(String) && value.include?("\0")
      @params << value
      parameter = "$#{@params.size}::#{type == 'boolean' ? 'boolean' : 'text'}"
      if OPERATORS.key?(operator)
        "COALESCE(#{column} #{OPERATORS.fetch(operator)} #{parameter}, FALSE)"
      else
        unsupported! unless type == "string"
        case operator
        when :co then "COALESCE(strpos(#{column}, #{parameter}) > 0, FALSE)"
        when :sw then "COALESCE(left(#{column}, length(#{parameter})) = #{parameter}, FALSE)"
        when :ew then "COALESCE(right(#{column}, length(#{parameter})) = #{parameter}, FALSE)"
        else unsupported!
        end
      end
    end
  end
end
