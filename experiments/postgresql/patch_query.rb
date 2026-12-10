# frozen_string_literal: true

require "scimable/protocol"
require "scimable/mutation_transaction"
require_relative "transaction"

# Reference-only generic Group PATCH persistence. The caller must authenticate
# and authorize before invocation. The database role and scope are host-owned.
class PostgresReferencePatchQuery
  def initialize(transaction:)
    @transaction = transaction
    @unit_of_work = Scimable::MutationTransaction.new(transaction)
    registry = Scimable::Protocol::BuiltInSchemas.registry(users: nil, groups: { external_ids: false })
    @engine = Scimable::Protocol::Patch::Application.new(registry: registry, resource_type: "Group")
  end

  def apply(scope:, resource_id:, raw:)
    raise Scimable::InvalidScope unless scope.instance_of?(Scimable::Scope)
    unless resource_id.is_a?(String) && resource_id.valid_encoding? && !resource_id.empty? && !resource_id.include?("\0")
      raise Scimable::InvalidRequest
    end
    @unit_of_work.call(scope: scope, resource_type: "Group", operation: :patch, resource_id: resource_id) do
      @transaction.with_connection(scope: scope, read_only: false) do |db, keys|
        db.exec("SET LOCAL statement_timeout = '2s'")
        params = keys + [resource_id]
        original = snapshot(db, params)
        result = @engine.apply(raw: raw, snapshot: original)
        persist(db, params, original, result.snapshot) if result.changed
        serialize(snapshot(db, params))
      end
    end
  end

  private

  def snapshot(db, params)
    row = db.exec_params("SELECT id, display_name FROM scim_lab.groups WHERE tenant=$1 AND directory=$2 AND id=$3", params).first
    raise Scimable::NotFound unless row
    members = db.exec_params("SELECT user_id FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id=$3 ORDER BY user_id", params)
    { "schemas" => [Scimable::Protocol::GroupWire::GROUP], "id" => row.fetch("id"),
      "displayName" => row.fetch("display_name"), "members" => members.map { |member| { "value" => member.fetch("user_id") } } }
  end

  def persist(db, params, original, proposed)
    name = proposed.fetch("displayName")
    raise Scimable::InvalidRequest if name.strip.empty? || name.include?("\0")
    previous = original.fetch("members").map { |member| member.fetch("value") }
    current = proposed.fetch("members", []).map { |member| member.fetch("value") }
    raise Scimable::InvalidRequest unless current.uniq == current && current.all? { |id| !id.empty? && !id.include?("\0") }
    if name != original.fetch("displayName")
      db.exec_params("UPDATE scim_lab.groups SET display_name=$4, name_key=$5 WHERE tenant=$1 AND directory=$2 AND id=$3", params + [name, name.downcase(:fold)])
    end
    (previous - current).each do |member|
      db.exec_params("DELETE FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id=$3 AND user_id=$4", params + [member])
    end
    (current - previous).each do |member|
      # Composite scoped foreign keys reject references outside the directory.
      db.exec_params("INSERT INTO scim_lab.memberships (tenant,directory,group_id,user_id) VALUES ($1,$2,$3,$4)", params + [member])
    end
  end

  def serialize(document)
    JSON.generate(document)
  end
end
