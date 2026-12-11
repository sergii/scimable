# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require_relative "adapter"
require_relative "user_patch"

class PostgreSQLGenericUserPatchHttpTest < Minitest::Test
  P = Scimable::Protocol

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @scopes = { "a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "a2" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one") }
    @profiles = { "strict" => :strict_rfc, "entra" => :entra_id, "okta" => :okta, "legacy" => :legacy }
    @transaction = PostgresReferenceTransaction.new(connection_factory: -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) })
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      scope = @scopes[token] || (@scopes.fetch("a") if @profiles.key?(token))
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token, compatibility_profile: @profiles.fetch(token, :strict_rfc)) if scope
    })
    @policy = ->(principal:, scope:, **) { principal.scope.equal?(scope) }
    @legacy = PostgresReferenceAdapter.new(transaction: @transaction, kind: :users)
    @generic = PostgresReferenceUserPatch.new(transaction: @transaction)
    @scopes.each_with_index do |(_token, scope), index|
      @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,'same',$3,$4,true)",
        [scope.tenant_key, scope.directory_key, "User #{index}", "user #{index}"])
    end
    @admin.exec("INSERT INTO scim_lab.users VALUES ('a','one','existing','Existing','existing',true)")
    @admin.exec("INSERT INTO scim_lab.groups VALUES ('a','one','g1','Team','team')")
    @admin.exec("INSERT INTO scim_lab.memberships VALUES ('a','one','g1','same')")
  end

  def teardown
    @admin&.close
  end

  def application(adapter: @generic, policy: @policy, **options)
    Scimable::Rack::Application.new(authentication: @authentication, authorize_discovery: ->(**) { true },
      users: { authorize: policy, adapter: @legacy, patch_adapter: adapter, unit_of_work: @transaction }.merge(options))
  end

  def op(verb, path, value = nil)
    result = { "op" => verb, "path" => path }
    result["value"] = value unless verb == "remove"
    result
  end

  def patch(app, *operations, token: "a", path: "/Users/same")
    raw = JSON.generate("schemas" => [P::Patch::SCHEMA], "Operations" => operations)
    response = ::Rack::MockRequest.new(::Rack::Lint.new(app)).request("PATCH", path,
      "SCRIPT_NAME" => "/scim", "HTTP_AUTHORIZATION" => "Bearer #{token}",
      "CONTENT_TYPE" => "application/scim+json", input: raw)
    [response.status, JSON.parse(response.body)]
  end

  def state(token = "a")
    scope = @scopes.fetch(token)
    row = @admin.exec_params("SELECT user_name,name_key,active FROM scim_lab.users WHERE tenant=$1 AND directory=$2 AND id='same'",
      [scope.tenant_key, scope.directory_key]).first
    row.values_at("user_name", "name_key", "active")
  end

  def test_deactivation_is_explicit_and_preserves_identity_and_memberships
    app = application
    status, body = patch(app, op("replace", "userName", "Straße"), op("replace", "active", false))
    assert_equal 200, status
    assert_equal "same", body.fetch("id")
    assert_equal false, body.fetch("active")
    assert_equal ["Straße", "strasse", "f"], state
    assert_equal ["User 1", "user 1", "t"], state("a2")
    assert_equal ["User 2", "user 2", "t"], state("b")
    assert_equal "1", @admin.exec("SELECT count(*) FROM scim_lab.memberships").first.fetch("count")
    assert_equal ["User"], app.capabilities.generic_patch_resource_types
    assert_equal 200, patch(app, op("replace", "active", false)).first
    assert_equal ["Straße", "strasse", "f"], state
    assert_equal 200, patch(app, op("replace", "active", true)).first
    assert_equal ["Straße", "strasse", "t"], state
  end

  def test_unassigned_lifecycle_never_reactivates_disabled_account
    app = application
    assert_equal 200, patch(app, op("replace", "active", false)).first
    [op("remove", "active"), op("replace", "active", nil), op("add", "active", nil)].each do |operation|
      status, body = patch(app, op("replace", "userName", "Changed"), operation)
      assert_equal 400, status
      assert_equal "mutability", body.fetch("scimType")
      assert_equal ["User 0", "user 0", "f"], state
    end
  end

  def test_generic_contract_requires_boolean_for_every_profile
    app = application
    @profiles.each_key do |token|
      status, body = patch(app, op("replace", "active", "False"), token: token)
      assert_equal 400, status
      assert_equal "invalidValue", body.fetch("scimType")
      assert_equal ["User 0", "user 0", "t"], state
    end
    @profiles.each_key do |token|
      assert_equal 200, patch(app, op("replace", "active", false), token: token).first
    end
    assert_equal ["User 0", "user 0", "f"], state
  end

  def test_uniqueness_and_required_or_readonly_attributes_are_atomic
    app = application
    status, body = patch(app, op("replace", "active", false), op("replace", "userName", "EXISTING"))
    assert_equal 409, status
    assert_equal "uniqueness", body.fetch("scimType")
    assert_equal ["User 0", "user 0", "t"], state
    %w[id userName].each do |path|
      status, body = patch(app, op("replace", "active", false), op("remove", path))
      assert_equal 400, status
      assert_equal "mutability", body.fetch("scimType")
      assert_equal ["User 0", "user 0", "t"], state
    end
  end

  def test_unsupported_storage_mapping_and_invalid_readback_roll_back
    status, body = patch(application(profile_attributes: true), op("replace", "active", false), op("add", "title", "Engineer"))
    assert_equal 400, status
    assert_equal "invalidValue", body.fetch("scimType")
    assert_equal ["User 0", "user 0", "t"], state
    invalid = ->(**args) { @generic.call(**args).merge(id: "wrong") }
    status, body = patch(application(adapter: invalid), op("replace", "active", false))
    assert_equal 500, status
    assert_equal "Internal provisioning error", body.fetch("detail")
    assert_equal ["User 0", "user 0", "t"], state
  end

  def test_policy_and_missing_user_fail_closed
    status, = patch(application(policy: ->(**) { false }), op("replace", "active", false))
    assert_equal 403, status
    status, = patch(application, op("replace", "active", false), path: "/Users/missing")
    assert_equal 404, status
    assert_equal ["User 0", "user 0", "t"], state
    assert_equal "4", @admin.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count")
  end

  def test_eager_serialization_failure_rolls_back_deactivation
    endpoint_type = Class.new(Scimable::Rack::UsersEndpoint) do
      private

      def json(status, document, headers = {})
        JSON.generate(Float::NAN) if status == 200
        super
      end
    end
    endpoint = endpoint_type.new(authentication: @authentication, authorize: @policy,
      adapter: @legacy, patch_adapter: @generic, unit_of_work: @transaction)
    raw = JSON.generate("schemas" => [P::Patch::SCHEMA], "Operations" => [op("replace", "active", false)])
    response = ::Rack::MockRequest.new(endpoint).request("PATCH", "/same", "SCRIPT_NAME" => "/scim/Users",
      "HTTP_AUTHORIZATION" => "Bearer a", "CONTENT_TYPE" => "application/scim+json", input: raw)
    assert_equal 500, response.status
    assert_equal ["User 0", "user 0", "t"], state
  end
end
