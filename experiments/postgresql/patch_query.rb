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
        document = mutate(db, keys, resource_id) { |original| @engine.apply(raw: raw, snapshot: original) }
        serialize(document)
      end
    end
  end

  # Adapter callback for the opt-in Rack PATCH contract. Authorization is
  # performed by Provisioning; the Rack endpoint owns the outer transaction.
  def call(scope:, operation:, resource_id:, payload:, query:)
    unless operation == :patch && resource_id.is_a?(String) && !resource_id.empty? &&
        query.nil? && payload.is_a?(Hash) && payload.keys == [:mutation]
      raise Scimable::InvalidRequest
    end
    mutation = payload.fetch(:mutation)
    unless mutation.instance_of?(Scimable::Protocol::Patch::Application::Prepared) && mutation.resource_type == "Group"
      raise Scimable::InvalidRequest
    end
    @transaction.with_active_write_connection(scope: scope) do |db, keys|
      document = mutate(db, keys, resource_id) { |original| mutation.apply(snapshot: original) }
      { id: document.fetch("id"), display_name: document.fetch("displayName"),
        member_ids: document.fetch("members").map { |member| member.fetch("value") } }
    end
  end

  private

  def mutate(db, keys, resource_id)
    db.exec("SET LOCAL statement_timeout = '2s'")
    params = keys + [resource_id]
    original = snapshot(db, params)
    result = yield(original)
    # The lab stores only these fields. Reject an opted-in mount with an
    # unsupported storage mapping instead of silently losing a mutation.
    unless (result.snapshot.keys - %w[schemas id displayName members]).empty? &&
        result.snapshot.fetch("schemas") == [Scimable::Protocol::GroupWire::GROUP]
      raise Scimable::InvalidRequest, "Unsupported group storage attributes"
    end
    persist(db, params, original, result.snapshot) if result.changed
    snapshot(db, params)
  end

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
