# frozen_string_literal: true

require "minitest/autorun"
require "scimable/rack"
require "uri"

class RackAuditRegressionTest < Minitest::Test
  def setup
    @verifications = 0
    @dispatches = 0
    scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    @auth = Scimable::Authentication.new(verify: ->(token) {
      @verifications += 1
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "actor") if token == "valid"
    })
    @rows = [{ id: "g1", display_name: "Engineering", external_id: "external-1", member_ids: [] }]
    @options = {
      authorize: ->(**) { true },
      adapter: ->(**) {
        @dispatches += 1
        Scimable::ListResult.new(rows: @rows, total_results: @rows.size)
      },
      unit_of_work: ->(**, &work) { work.call },
      external_ids: true,
      versioned: true
    }
    @app = Scimable::Rack::Application.new(authentication: @auth, authorize_discovery: ->(**) { true },
      groups: @options, authorize_bulk: ->(**) { true })
  end

  def request(path, filter: nil, authorization: "Bearer valid", method: "GET")
    @app.call("REQUEST_METHOD" => method, "SCRIPT_NAME" => "/scim/v2", "PATH_INFO" => path,
      "QUERY_STRING" => filter ? URI.encode_www_form(filter: filter) : "",
      "HTTP_AUTHORIZATION" => authorization)
  end

  def test_versioned_legacy_group_filter_preserves_wire_key_lookup
    ['displayName eq "ENGINEERING"', 'externalId eq "external-1"'].each do |filter|
      status, _, body = request("/Groups", filter: filter)
      assert_equal 200, status, body.join
      row = JSON.parse(body.join).fetch("Resources").fetch(0)
      assert_equal "g1", row.fetch("id")
      assert_match(/\A"[a-f0-9]{64}"\z/, row.fetch("meta").fetch("version"))
    end
  end

  def test_versioned_legacy_group_filter_still_rejects_nonmatching_adapter_rows
    status, _, _ = request("/Groups", filter: 'displayName eq "Other"')
    assert_equal 500, status
  end

  def test_invalid_utf8_authorization_fails_closed_before_verifier
    invalid = "Bearer \xff".dup.force_encoding(Encoding::UTF_8)
    [["/Groups", "GET"], ["/ServiceProviderConfig", "GET"], ["/Bulk", "POST"]].each do |path, method|
      status, headers, _ = request(path, authorization: invalid, method: method)
      assert_equal 401, status
      assert_equal 'Bearer realm="scim"', headers.fetch("www-authenticate")
    end
    assert_equal 0, @verifications
    assert_equal 0, @dispatches
    assert_equal 200, request("/Groups").first
    assert_equal 1, @verifications
    assert_equal 1, @dispatches
  end
end
