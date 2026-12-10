# frozen_string_literal: true

require "minitest/autorun"
require_relative "patch_query"

class PostgreSQLGenericPatchQueryTest < Minitest::Test
  P = Scimable::Protocol

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @transaction = PostgresReferenceTransaction.new(connection_factory: -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) })
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    @foreign = Scimable::Scope.new(tenant_key: "b", directory_key: "one")
    @query = PostgresReferencePatchQuery.new(transaction: @transaction)
    [@scope, @other, @foreign].each_with_index do |scope, i|
      keys = [scope.tenant_key, scope.directory_key]
      @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,'u1','One','one',true)", keys)
      @admin.exec_params("INSERT INTO scim_lab.groups VALUES ($1,$2,'same',$3,$4)", keys + ["Team #{i}", "team #{i}"])
      @admin.exec_params("INSERT INTO scim_lab.memberships VALUES ($1,$2,'same','u1')", keys)
    end
    @admin.exec("INSERT INTO scim_lab.users VALUES ('a','one','u2','Two','two',true), ('a','two','other','Other','other',true), ('b','one','foreign','Foreign','foreign',true)")
  end

  def teardown
    @admin&.close
  end

  def op(verb, path, value = nil)
    result = { "op" => verb, "path" => path }
    result["value"] = value unless verb == "remove"
    result
  end

  def apply(*operations, scope: @scope, query: @query, id: "same")
    raw = JSON.generate("schemas" => [P::Patch::SCHEMA], "Operations" => operations)
    JSON.parse(query.apply(scope: scope, resource_id: id, raw: raw))
  end

  def state(scope = @scope)
    keys = [scope.tenant_key, scope.directory_key]
    name = @admin.exec_params("SELECT display_name FROM scim_lab.groups WHERE tenant=$1 AND directory=$2 AND id='same'", keys).first.fetch("display_name")
    members = @admin.exec_params("SELECT user_id FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id='same' ORDER BY user_id", keys).map { |row| row.fetch("user_id") }
    [name, members]
  end

  def test_generic_patch_persists_delta_and_preserves_other_scopes
    result = apply(op("replace", "displayName", "Changed"), op("add", "members", [{ "value" => "u2" }, { "value" => "u2" }]),
      op("remove", 'members[value eq "u1"]'))
    assert_equal "Changed", result.fetch("displayName")
    assert_equal [{ "value" => "u2" }], result.fetch("members")
    assert_equal ["Changed", ["u2"]], state
    assert_equal ["Team 1", ["u1"]], state(@other)
    assert_equal ["Team 2", ["u1"]], state(@foreign)
  end

  def test_late_invalid_operation_preserves_database
    error = assert_raises(P::WireError) { apply(op("replace", "displayName", "Changed"), op("remove", "id")) }
    assert_equal "mutability", error.scim_type
    assert_equal ["Team 0", ["u1"]], state
  end

  def test_foreign_membership_fails_after_local_writes_and_rolls_back
    %w[other foreign].each do |member|
      assert_raises(Scimable::InvalidRequest) do
        apply(op("replace", "displayName", "Changed"), op("replace", "members", [{ "value" => member }]))
      end
      assert_equal ["Team 0", ["u1"]], state
    end
    assert_equal ["Team 1", ["u1"]], state(@other)
    assert_equal ["Team 2", ["u1"]], state(@foreign)
  end

  def test_serialization_failure_rolls_back_local_writes
    failing = Class.new(PostgresReferencePatchQuery) do
      private

      def serialize(_document)
        JSON.generate(Float::NAN)
      end
    end.new(transaction: @transaction)
    assert_raises(JSON::GeneratorError) do
      apply(op("replace", "displayName", "Changed"), op("replace", "members", [{ "value" => "u2" }]), query: failing)
    end
    assert_equal ["Team 0", ["u1"]], state
  end

  def test_missing_group_does_not_create_resource
    assert_raises(Scimable::NotFound) { apply(op("replace", "displayName", "Changed"), id: "missing") }
    assert_equal ["Team 0", ["u1"]], state
  end
end
