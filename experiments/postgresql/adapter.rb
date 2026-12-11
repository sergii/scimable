# frozen_string_literal: true

require "pg"
require "securerandom"
require "scimable/rack"
require_relative "transaction"
require_relative "filter_query"

# Disposable reference host for core Users and direct Groups only. No provider
# credentials, extensions, audit delivery, production pool or migrations.
class PostgresReferenceAdapter
  def initialize(connection_factory: nil, kind:, transaction: nil)
    raise ArgumentError unless %i[users groups].include?(kind)
    raise ArgumentError unless transaction || connection_factory.respond_to?(:call)
    @transaction = transaction || PostgresReferenceTransaction.new(connection_factory: connection_factory)
    @kind = kind
    @filter_query = PostgresReferenceFilterQuery.new(transaction: @transaction, resource_type: kind == :users ? "User" : "Group")
  end

  def call(scope:, operation:, resource_id:, payload:, query:)
    @transaction.with_connection(scope: scope, read_only: %i[list fetch].include?(operation)) do |db, keys|
      case operation
      when :list
        if query.instance_of?(Scimable::FilterListQuery)
          raise Scimable::InvalidRequest unless resource_id.nil? && payload.nil?
          page = @filter_query.page_for(scope: scope, query: query)
          Scimable::ListResult.new(rows: materialize_filter_page(db, keys, page.ids), total_results: page.total_results)
        else
          list(db, keys, query)
        end
      when :fetch then fetch(db, keys, resource_id)
      when :create, :replace, :patch then write(db, scope, keys, operation, resource_id, payload)
      when :remove
        raise Scimable::NotFound if db.exec_params("DELETE FROM #{table} WHERE tenant=$1 AND directory=$2 AND id=$3", keys + [resource_id]).cmd_tuples.zero?
        true
      else raise Scimable::InvalidRequest
      end
    end
  end

  private

  def table = "scim_lab.#{@kind}"
  def label = @kind == :users ? :user_name : :display_name

  def fold(value)
    raise Scimable::InvalidRequest unless value.is_a?(String) && value.valid_encoding? && !value.include?("\0")
    value.encode(Encoding::UTF_8).downcase(:fold)
  end

  def list(db, keys, query)
    raise Scimable::InvalidRequest unless query.instance_of?(Scimable::ListQuery)
    where = "tenant=$1 AND directory=$2"
    params = keys.dup
    if query.attribute
      raise Scimable::InvalidRequest unless query.attribute == label
      where += " AND name_key=$3"
      params << fold(query.value)
    end
    total = db.exec_params("SELECT count(*) FROM #{table} WHERE #{where}", params)[0].fetch("count").to_i
    return Scimable::ListResult.new(rows: [], total_results: total) if query.count.zero? || query.start_index > total
    rows = db.exec_params("SELECT * FROM #{table} WHERE #{where} ORDER BY id LIMIT $#{params.size + 1} OFFSET $#{params.size + 2}", params + [query.count, query.start_index - 1])
    Scimable::ListResult.new(rows: rows.map { |row| snapshot(db, keys, row) }, total_results: total)
  end

  # The page IDs were selected in this same scoped transaction. Fetch in
  # batches, retaining SQL page order and bounding membership materialization.
  def materialize_filter_page(db, keys, ids)
    return [] if ids.empty?

    params = keys + ids
    placeholders = ids.each_index.map { |index| "$#{index + 3}" }.join(",")
    rows = db.exec_params("SELECT * FROM #{table} WHERE tenant=$1 AND directory=$2 AND id IN (#{placeholders})", params)
    by_id = rows.to_h { |row| [row.fetch("id"), row] }
    raise TypeError, "Incomplete filter page" unless by_id.size == ids.size

    if @kind == :users
      return ids.map { |id| snapshot(db, keys, by_id.fetch(id)) }
    end

    members = db.exec_params("SELECT group_id, user_id FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id IN (#{placeholders}) ORDER BY group_id, user_id LIMIT 10001", params)
    raise TypeError, "Filter page membership budget exceeded" if members.ntuples > 10_000
    grouped = members.group_by { |member| member.fetch("group_id") }
    ids.map do |id|
      values = grouped.fetch(id, []).map { |member| member.fetch("user_id") }
      raise TypeError, "Filter group membership budget exceeded" if values.size > 1000
      { id: id, display_name: by_id.fetch(id).fetch("display_name"), member_ids: values }
    end
  end

  def fetch(db, keys, id)
    row = db.exec_params("SELECT * FROM #{table} WHERE tenant=$1 AND directory=$2 AND id=$3", keys + [id]).first
    raise Scimable::NotFound unless row
    snapshot(db, keys, row)
  end

  def snapshot(db, keys, row)
    result = { id: row.fetch("id"), label => row.fetch(label.to_s) }
    if @kind == :users
      result[:active] = row.fetch("active") == "t"
    else
      result[:member_ids] = db.exec_params("SELECT user_id FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id=$3 ORDER BY user_id", keys + [result.fetch(:id)]).map { |r| r.fetch("user_id") }
    end
    result
  end

  def write(db, scope, keys, operation, id, payload)
    old = fetch(db, keys, id) unless operation == :create
    id = SecureRandom.uuid if operation == :create
    if @kind == :users
      row = case operation
      when :create then payload.merge(id: id)
      when :replace then Scimable::UserData.apply_replacement(old, payload)
      when :patch then Scimable::UserData.apply_patch(old, payload)
      end
      raise Scimable::InvalidRequest unless (row.keys - %i[id user_name active]).empty? && [true, false].include?(row[:active])
    else
      planner = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) {
        scope.instance_of?(Scimable::Scope) && db.exec_params("SELECT 1 FROM scim_lab.users WHERE tenant=$1 AND directory=$2 AND id=$3", keys + [member_id]).ntuples == 1
      })
      row = operation == :patch ? planner.patch(scope: scope, original: old, payload: payload) : planner.replacement(scope: scope, id: id, payload: payload, current: old ? old.fetch(:member_ids) : [])
    end
    name = row.fetch(label)
    columns = @kind == :users ? ", active" : ""
    values = @kind == :users ? ", $6" : ""
    updates = @kind == :users ? ", active=excluded.active" : ""
    params = keys + [id, name, fold(name)]
    params << row.fetch(:active) if @kind == :users
    sql = "INSERT INTO #{table} (tenant,directory,id,#{label},name_key#{columns}) VALUES ($1,$2,$3,$4,$5#{values})"
    sql += " ON CONFLICT (tenant,directory,id) DO UPDATE SET #{label}=excluded.#{label}, name_key=excluded.name_key#{updates}" unless operation == :create
    db.exec_params(sql, params)
    if @kind == :groups
      db.exec_params("DELETE FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id=$3", keys + [id])
      row.fetch(:member_ids).each do |member|
        db.exec_params("INSERT INTO scim_lab.memberships (tenant,directory,group_id,user_id) VALUES ($1,$2,$3,$4)", keys + [id, member])
      end
    end
    fetch(db, keys, id)
  end
end
