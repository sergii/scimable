# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require_relative "adapter"
require_relative "patch_query"

class PostgreSQLGenericPatchHttpTest < Minitest::Test
  P = Scimable::Protocol

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @scopes = { "a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "a2" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one") }
    @connections = 0
    @transaction = PostgresReferenceTransaction.new(connection_factory: -> {
      @connections += 1
      PG.connect(ENV.fetch("SCIM_LAB_APP_URL"))
    })
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      scope = @scopes[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if scope
    })
    @policy = ->(principal:, scope:, **) { principal.scope.equal?(scope) }
    @legacy = PostgresReferenceAdapter.new(transaction: @transaction, kind: :groups)
    @generic = PostgresReferencePatchQuery.new(transaction: @transaction)
    @scopes.each_with_index do |(_token, scope), index|
      keys = [scope.tenant_key, scope.directory_key]
      @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,'u1','One','one',true)", keys)
      @admin.exec_params("INSERT INTO scim_lab.groups VALUES ($1,$2,'same',$3,$4)", keys + ["Team #{index}", "team #{index}"])
      @admin.exec_params("INSERT INTO scim_lab.memberships VALUES ($1,$2,'same','u1')", keys)
    end
    @admin.exec("INSERT INTO scim_lab.users VALUES ('a','one','u2','Two','two',true), ('a','two','other','Other','other',true), ('b','one','foreign','Foreign','foreign',true)")
  end

  def teardown
    @admin&.close
  end

  def application(adapter: @generic, policy: @policy, transaction: @transaction)
    Scimable::Rack::Application.new(authentication: @authentication, authorize_discovery: ->(**) { true },
      groups: { authorize: policy, adapter: @legacy, patch_adapter: adapter, unit_of_work: transaction })
  end

  def op(verb, path, value = nil)
    result = { "op" => verb, "path" => path }
    result["value"] = value unless verb == "remove"
    result
  end

  def patch(app, *operations, token: "a", path: "/Groups/same", raw: nil)
    options = { "SCRIPT_NAME" => "/scim", "CONTENT_TYPE" => "application/scim+json",
      input: raw || JSON.generate("schemas" => [P::Patch::SCHEMA], "Operations" => operations) }
    options["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    before = @connections
    response = ::Rack::MockRequest.new(::Rack::Lint.new(app)).request("PATCH", path, options)
    [response.status, JSON.parse(response.body), @connections - before]
  end

  def state(token = "a")
    scope = @scopes.fetch(token)
    keys = [scope.tenant_key, scope.directory_key]
    name = @admin.exec_params("SELECT display_name FROM scim_lab.groups WHERE tenant=$1 AND directory=$2 AND id='same'", keys).first.fetch("display_name")
    ids = @admin.exec_params("SELECT user_id FROM scim_lab.memberships WHERE tenant=$1 AND directory=$2 AND group_id='same' ORDER BY user_id", keys).map { |row| row.fetch("user_id") }
    [name, ids]
  end

  def test_prepared_generic_patch_and_projection_in_one_transaction
    app = application
    status, body, connections = patch(app, op("replace", "displayName", "Changed"),
      op("add", "members", [{ "value" => "u2" }]), op("remove", 'members[value eq "u1"]'),
      op("replace", 'members[value eq "u2"]', { "value" => "u2" }), path: "/Groups/same?attributes=id")
    assert_equal 200, status
    assert_equal 1, connections
    assert_equal "same", body.fetch("id")
    refute body.key?("members")
    assert_equal ["Changed", ["u2"]], state
    assert_equal ["Team 1", ["u1"]], state("a2")
    assert_equal ["Team 2", ["u1"]], state("b")
    assert_equal ["Group"], app.capabilities.generic_patch_resource_types
  end

  def test_late_mutation_and_cross_scope_reference_errors_roll_back
    app = application
    status, body, = patch(app, op("replace", "displayName", "Changed"), op("remove", "id"))
    assert_equal 400, status
    assert_equal "mutability", body.fetch("scimType")
    assert_equal ["Team 0", ["u1"]], state
    %w[other foreign].each do |member|
      status, body, = patch(app, op("replace", "displayName", "Changed"), op("replace", "members", [{ "value" => member }]))
      assert_equal 400, status
      assert_equal "invalidValue", body.fetch("scimType")
      assert_equal ["Team 0", ["u1"]], state
    end
    assert_equal ["Team 1", ["u1"]], state("a2")
    assert_equal ["Team 2", ["u1"]], state("b")
  end

  def test_invalid_returned_snapshot_rolls_back_prior_writes
    invalid = ->(**args) { @generic.call(**args).merge(id: "wrong") }
    status, body, connections = patch(application(adapter: invalid), op("replace", "displayName", "Changed"))
    assert_equal 500, status
    assert_equal 1, connections
    assert_equal "Internal provisioning error", body.fetch("detail")
    assert_equal ["Team 0", ["u1"]], state
  end

  def test_eager_http_serialization_failure_rolls_back
    endpoint_type = Class.new(Scimable::Rack::GroupsEndpoint) do
      private

      def json(status, document, headers = {})
        JSON.generate(Float::NAN) if status == 200
        super
      end
    end
    endpoint = endpoint_type.new(authentication: @authentication, authorize: @policy,
      adapter: @legacy, patch_adapter: @generic, unit_of_work: @transaction)
    raw = JSON.generate("schemas" => [P::Patch::SCHEMA], "Operations" => [op("replace", "displayName", "Changed")])
    response = ::Rack::MockRequest.new(endpoint).request("PATCH", "/same", "SCRIPT_NAME" => "/scim/Groups",
      "HTTP_AUTHORIZATION" => "Bearer a", "CONTENT_TYPE" => "application/scim+json", input: raw)
    assert_equal 500, response.status
    assert_equal ["Team 0", ["u1"]], state
  end

  def test_authentication_policy_and_invalid_document_do_not_call_adapter
    calls = []
    adapter = ->(**args) { calls << args; @generic.call(**args) }
    app = application(adapter: adapter)
    assert_equal 401, patch(app, op("replace", "displayName", "Changed"), token: nil).first
    assert_equal 403, patch(application(adapter: adapter, policy: ->(**) { false }), op("replace", "displayName", "Changed")).first
    status, body, connections = patch(app, raw: '{"schemas":[],"schemas":[],"Operations":[]}')
    assert_equal 400, status
    assert_equal "invalidSyntax", body.fetch("scimType")
    assert_equal 0, connections
    assert_empty calls
    assert_equal ["Team 0", ["u1"]], state
  end

  def test_explicit_unit_of_work_required_and_missing_outer_transaction_rejected
    assert_raises(ArgumentError) { application(transaction: nil) }
    fake = ->(**, &work) { work.call }
    status, body, connections = patch(application(transaction: fake), op("replace", "displayName", "Changed"))
    assert_equal 400, status
    assert_equal "invalidValue", body.fetch("scimType")
    assert_equal 0, connections
    assert_equal ["Team 0", ["u1"]], state
  end
end
