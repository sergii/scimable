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
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "provider-okta", compatibility_profile: :okta) if token == "valid"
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

  private

  def app(**options)
    Scimable::Rack::Application.new(authentication: @auth, authorize_discovery: ->(**) { true },
      users: {
        authorize: ->(**) { true },
        adapter: ->(operation:, payload:, **) {
          @calls << operation
          payload.merge(id: "fixture-user", group_ids: [])
        },
        unit_of_work: ->(**, &work) { work.call },
        groups_path: "/scim/v2/Groups"
      }.merge(options), groups: { authorize: ->(**) { true }, adapter: ->(**) { raise "Unexpected group operation" } })
  end

  def request(application, payload)
    application.call("REQUEST_METHOD" => "POST", "SCRIPT_NAME" => "/scim/v2", "PATH_INFO" => "/Users",
      "QUERY_STRING" => "", "HTTP_AUTHORIZATION" => "Bearer valid", "CONTENT_TYPE" => "application/scim+json",
      "rack.input" => StringIO.new(JSON.generate(payload)))
  end
end
