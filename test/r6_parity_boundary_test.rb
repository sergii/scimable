# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"

class R6ParityBoundaryTest < Minitest::Test
  P = Scimable::Protocol
  ROOT = "/scim/v2"
  USER = P::UserWire::USER
  PATCH = P::UserWire::PATCH

  def setup
    @verified = []
    @writes = []
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    @auth = Scimable::Authentication.new(verify: ->(token) {
      @verified << token
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "connector") if token == "allowed"
    })
    @rows = {}
    @adapter = ->(scope:, operation:, resource_id:, payload:, query:) {
      assert_same @scope, scope
      case operation
      when :create
        @writes << operation
        @rows["u1"] = payload.merge(id: "u1")
      when :fetch
        @rows.fetch(resource_id) { raise Scimable::NotFound }
      when :patch
        @writes << operation
        @rows[resource_id] = Scimable::UserData.apply_patch(@rows.fetch(resource_id), payload)
      when :remove
        @writes << operation
        @rows.delete(resource_id)
      else
        flunk "Unexpected adapter operation"
      end
    }
    @app = Scimable::Rack::Application.new(authentication: @auth, authorize_discovery: ->(**) { true },
      users: { authorize: ->(**) { true }, adapter: @adapter })
  end

  def request(method, path, raw: nil, type: "application/scim+json", credential: "Bearer allowed")
    options = { "SCRIPT_NAME" => ROOT, "HTTP_AUTHORIZATION" => credential, "CONTENT_TYPE" => type }
    options[:input] = raw unless raw.nil?
    Rack::MockRequest.new(Rack::Lint.new(@app)).request(method, path, options)
  end

  def valid_body
    JSON.generate(schemas: [USER], userName: "Ada", active: true)
  end

  def test_unsupported_media_type_and_malformed_json_fail_before_storage
    cases = [
      ["text/plain", valid_body],
      ["application/xml", valid_body],
      ["application/scim+json", "{\"schemas\":[\"#{USER}\"],\"userName\":\"Ada\",\"userName\":\"Bob\"}"],
      ["application/scim+json", "{\"schemas\":[\"#{USER}\"],\"userName\":\"\\uD800\"}"],
      ["application/scim+json", valid_body + (" " * P::GroupWire::MAX_BODY)],
      ["application/scim+json", JSON.generate(schemas: [USER], userName: "Ada", tenant_key: "foreign")]
    ]
    cases.each do |type, raw|
      response = request("POST", "/Users", type: type, raw: raw)
      assert_equal 400, response.status, type
      assert_equal "application/scim+json", response["content-type"]
    end
    assert_empty @writes
    assert_empty @rows
  end

  def test_supported_media_types_and_storage_neutral_contract
    %w[application/scim+json application/json].each do |type|
      response = request("POST", "/Users", type: type, raw: valid_body)
      assert_equal 201, response.status, response.body
      assert_equal "u1", JSON.parse(response.body).fetch("id")
      assert_equal "Ada", JSON.parse(request("GET", "/Users/u1").body).fetch("userName")
      patch = JSON.generate(schemas: [PATCH], Operations: [{ op: "replace", path: "active", value: false }])
      assert_equal 200, request("PATCH", "/Users/u1", raw: patch).status
      refute @rows.fetch("u1").fetch(:active)
      assert_equal 204, request("DELETE", "/Users/u1").status
      assert_equal 404, request("GET", "/Users/u1").status
    end
    refute Gem.loaded_specs.key?("activerecord")
    refute Gem.loaded_specs.key?("railties")
  end

  def test_basic_and_other_authentication_schemes_are_not_silently_accepted
    ["Basic YWRhOnBhc3M=", "Digest token", "Bearer allowed,other"].each do |credential|
      response = request("POST", "/Users", raw: valid_body, credential: credential)
      assert_equal 401, response.status
      assert_match(/Bearer/i, response["www-authenticate"])
    end
    assert_empty @verified
    assert_empty @writes
    config = JSON.parse(request("GET", "/ServiceProviderConfig").body)
    assert_equal ["oauthbearertoken"], config.fetch("authenticationSchemes").map { |scheme| scheme.fetch("type") }
    refute config.fetch("changePassword").fetch("supported")
  end

  def test_metadata_does_not_enable_unsupported_executable_mutability
    [
      { mutability: "readOnly" }, { mutability: "immutable" }, { mutability: "writeOnly" },
      { returned: "never" }, { uniqueness: "server" }, { uniqueness: "global" }, { type: "reference" }
    ].each do |options|
      schema = P::SchemaDefinition.define(id: "urn:example:scim:schemas:2.0:Policy", name: "Policy") do |s|
        s.attribute("code", **options)
      end
      assert_raises(ArgumentError, options.inspect) { P::CustomExtensions.new([schema]) }
      assert_raises(ArgumentError, options.inspect) { P::CustomResource.new(name: "Policy", endpoint: "/Policies", schema: schema) }
    end
  end

  def test_unsupported_identity_mutation_does_not_reach_storage
    assert_equal 201, request("POST", "/Users", raw: valid_body).status
    @writes.clear
    patch = JSON.generate(schemas: [PATCH], Operations: [{ op: "replace", path: "id", value: "other" }])
    assert_equal 400, request("PATCH", "/Users/u1", raw: patch).status
    assert_empty @writes
    assert_equal "u1", @rows.fetch("u1").fetch(:id)
  end
end
