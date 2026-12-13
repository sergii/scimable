# frozen_string_literal: true

require "minitest/autorun"
require "scimable/rack"
require "stringio"

# Shape observed on two real Okta POST /Users failures, 2026-12-13.
# All values below are invented; no original payload or password was retained.
class OktaLiveCreateContractTest < Minitest::Test
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  FIXTURE = {
    "schemas" => [USER],
    "userName" => "synthetic@example.test",
    "name" => { "givenName" => "Synthetic", "familyName" => "User" },
    "emails" => [{ "primary" => true, "value" => "synthetic@example.test", "type" => "work" }],
    "displayName" => "Synthetic User",
    "locale" => "en_US",
    "externalId" => "fixture-external-id",
    "groups" => [],
    "password" => "synthetic-placeholder-not-a-real-password",
    "active" => true
  }.freeze

  def setup
    @calls = []
    scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "okta")
    @auth = Scimable::Authentication.new(verify: ->(token) {
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "provider", compatibility_profile: token == "valid" ? :okta : :strict_rfc) if %w[valid strict].include?(token)
    })
  end

  def test_default_contract_still_rejects_observed_okta_shape_before_adapter
    status, _, body = request(app, FIXTURE)
    assert_equal 400, status
    assert_equal "invalidValue", JSON.parse(body.join).fetch("scimType")
    assert_empty @calls
    refute_includes body.join, FIXTURE.fetch("password")
  end

  def test_existing_profile_support_does_not_accept_password_by_default
    status, _, body = request(app(profile_attributes: true, external_ids: true), FIXTURE)
    assert_equal 400, status
    assert_equal "invalidValue", JSON.parse(body.join).fetch("scimType")
    assert_empty @calls
  end

  def test_existing_wire_profile_contract_without_password_can_round_trip
    status, _, body = request(app(profile_attributes: true, external_ids: true), FIXTURE.except("password"))
    assert_equal 201, status, body.join
    result = JSON.parse(body.join)
    %w[userName name emails displayName locale externalId active groups].each do |key|
      assert_equal FIXTURE.fetch(key), result.fetch(key), key
    end
    refute result.key?("password")
    assert_equal 1, @calls.size
  end

  def test_explicit_okta_create_compatibility_does_not_forward_password
    mount = app(profile_attributes: true, external_ids: true, ignore_okta_create_password: true)
    status, _, body = request(mount, FIXTURE)
    assert_equal 201, status, body.join
    refute_includes body.join, FIXTURE.fetch("password")
    refute_includes JSON.generate(@calls), FIXTURE.fetch("password")
    assert_equal 400, request(mount, FIXTURE, token: "strict").first
    assert_equal 400, request(mount, FIXTURE.merge("password" => 123)).first
    assert_equal 400, request(mount, FIXTURE.merge("Password" => "duplicate")).first
    assert_equal 400, request(mount, FIXTURE.merge("unknown" => "value")).first
    assert_equal 400, request(mount, FIXTURE.except("groups"), method: "PUT", path: "/Users/fixture-user").first
    assert_equal 1, @calls.size
  end

  # Reconstructed from the shape-only live PUT diagnostic, not its raw values.
  def test_okta_put_accepts_echoed_server_metadata_without_forwarding_it
    mount = app(profile_attributes: true, external_ids: true)
    path = "/Users/fixture-user"
    payload = FIXTURE.except("password").merge("id" => "fixture-user",
      "meta" => { "resourceType" => "User", "location" => "https://example.test/untrusted-location" })
    status, _, body = request(mount, payload, method: "PUT", path: path)
    assert_equal 200, status, body.join
    row = JSON.parse(body.join)
    assert_equal "fixture-user", row.fetch("id")
    assert_equal "/scim/v2/Users/fixture-user", row.dig("meta", "location")
    assert_equal "User", row.dig("meta", "resourceType")
    assert_equal 1, @calls.size
    assert_equal :replace, @calls.first.first
    refute @calls.first.last.key?(:meta)
    refute_includes JSON.generate(@calls), "untrusted-location"
    assert_equal 400, request(mount, payload, method: "PUT", path: path, token: "strict").first
    assert_equal 400, request(mount, payload.merge("id" => "different-user"), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("Meta" => {}), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("meta" => "bad"), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("meta" => { "unknown" => "value" }), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("meta" => { "location" => 123 }), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("meta" => { "location" => "x" * 2049 }), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.merge("password" => "unused"), method: "PUT", path: path).first
    assert_equal 400, request(mount, payload.except("id")).first
    assert_equal 1, @calls.size
  end

  private

  def app(**options)
    Scimable::Rack::Application.new(authentication: @auth, authorize_discovery: ->(**) { true },
      users: {
        authorize: ->(**) { true },
        adapter: ->(operation:, payload:, **) {
          @calls << [operation, payload]
          payload.merge(id: "fixture-user", group_ids: [])
        },
        unit_of_work: ->(**, &work) { work.call },
        groups_path: "/scim/v2/Groups"
      }.merge(options), groups: { authorize: ->(**) { true }, adapter: ->(**) { raise "Unexpected group operation" } })
  end

  def request(application, payload, token: "valid", method: "POST", path: "/Users")
    application.call("REQUEST_METHOD" => method, "SCRIPT_NAME" => "/scim/v2", "PATH_INFO" => path,
      "QUERY_STRING" => "", "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      "rack.input" => StringIO.new(JSON.generate(payload)))
  end
end
