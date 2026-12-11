# frozen_string_literal: true

require "scimable/rack"
require_relative "transaction"

# Minimal User persistence for the disposable PostgreSQL host.
# Authentication and policy are enforced by the Rack provisioning gateway.
class PostgresReferenceUserPatch
  def initialize(transaction:)
    @transaction = transaction
  end

  def call(scope:, operation:, resource_id:, payload:, query:)
    unless operation == :patch && resource_id.is_a?(String) &&
        resource_id.ascii_only? && Scimable::Rack::ResourceEndpoint::ID.match?(resource_id) &&
        query.nil? && payload.is_a?(Hash) && payload.keys == [:mutation]
      raise Scimable::InvalidRequest
    end
    mutation = payload.fetch(:mutation)
    unless mutation.instance_of?(Scimable::Protocol::Patch::Application::Prepared) && mutation.resource_type == "User"
      raise Scimable::InvalidRequest
    end

    @transaction.with_active_write_connection(scope: scope) do |db, keys|
      db.exec("SET LOCAL statement_timeout = '2s'")
      params = keys + [resource_id]
      original = snapshot(db, params)
      result = mutation.apply(snapshot: original)
      proposed = result.snapshot
      validate!(proposed)
      if result.changed
        name = proposed.fetch("userName")
        db.exec_params("UPDATE scim_lab.users SET user_name=$4, name_key=$5, active=$6 WHERE tenant=$1 AND directory=$2 AND id=$3",
          params + [name, name.downcase(:fold), proposed.fetch("active")])
      end
      Scimable::UserData.from_wire(snapshot(db, params))
    end
  end

  private

  def snapshot(db, params)
    row = db.exec_params("SELECT id,user_name,active FROM scim_lab.users WHERE tenant=$1 AND directory=$2 AND id=$3 FOR UPDATE", params).first
    raise Scimable::NotFound unless row
    { "schemas" => [Scimable::Protocol::UserWire::USER], "id" => row.fetch("id"),
      "userName" => row.fetch("user_name"), "active" => row.fetch("active") == "t" }
  end

  def validate!(document)
    unless (document.keys - %w[schemas id userName active]).empty? &&
        document.fetch("schemas") == [Scimable::Protocol::UserWire::USER]
      raise Scimable::InvalidRequest, "Unsupported User storage attributes"
    end
    # The reference schema has a NOT NULL boolean. Never translate absence
    # into true or false, and never implicitly restore a disabled account.
    unless document.key?("active")
      raise Scimable::Protocol::WireError.new("Lifecycle assignment required by host", scim_type: "mutability")
    end
    Scimable::Protocol::UserWire.username(document.fetch("userName"))
    Scimable::Protocol::UserWire.boolean(document.fetch("active"))
  end
end
