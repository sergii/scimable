# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"

class ErrorReportingTest < Minitest::Test
  def setup
    @reported = []
    @scope = Scimable::Scope.new(tenant_key: "private-tenant", directory_key: "private-directory")
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      raise IOError, "private verification error" if token == "outage"
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "private-actor") if token == "valid"
    })
    @reporter = ->(exception, context) { @reported << [exception, context] }
  end

  def endpoint(kind: :user, authorize: ->(**) { true }, adapter: ->(**) { raise IOError, "private adapter error" }, on_error: @reporter)
    klass = kind == :user ? Scimable::Rack::UsersEndpoint : Scimable::Rack::GroupsEndpoint
    klass.new(authentication: @authentication, authorize: authorize, adapter: adapter, on_error: on_error)
  end

  def request(app, path = "/", token: "valid", method: "GET", body: nil)
    headers = { "HTTP_AUTHORIZATION" => "Bearer #{token}", "SCRIPT_NAME" => "/private-mount", "HTTP_X_REQUEST_ID" => "untrusted-request-id" }
    headers.merge!("CONTENT_TYPE" => "application/scim+json", input: JSON.generate(body)) if body
    ::Rack::MockRequest.new(::Rack::Lint.new(app)).request(method, path, headers)
  end

  def assert_report(response, kind, stage, operation = nil)
    assert_equal 500, response.status
    assert_equal "no-store", response["cache-control"]
    assert_equal "Internal provisioning error", JSON.parse(response.body).fetch("detail")
    refute_match(/private|outage|untrusted/, response.body)
    exception, context = @reported.last
    assert_kind_of StandardError, exception
    assert_equal %i[correlation_id operation resource_type stage], context.keys.sort
    assert context.frozen?
    assert context.fetch(:correlation_id).frozen?
    assert_match(/\A[0-9a-f-]{36}\z/, context.fetch(:correlation_id))
    assert_equal kind, context.fetch(:resource_type)
    assert_equal stage, context.fetch(:stage)
    operation.nil? ? assert_nil(context.fetch(:operation)) : assert_equal(operation, context.fetch(:operation))
    refute_match(/private|outage|untrusted/, context.inspect)
  end

  def test_unexpected_failures_are_reported_once_without_request_metadata
    assert_report(request(endpoint, "/private-resource?private=query", token: "outage"), :user, :authentication)
    assert_report(request(endpoint(kind: :group), "/private-resource"), :group, :resource_operation, :fetch)
    assert_equal 2, @reported.size
    assert_equal 2, @reported.map { |_, context| context.fetch(:correlation_id) }.uniq.size
  end

  def test_expected_protocol_errors_are_not_reported
    assert_equal 401, request(endpoint, token: "unknown").status
    assert_equal 403, request(endpoint(authorize: ->(**) { false })).status
    assert_equal 400, request(endpoint, "/?count=1&count=2").status
    assert_equal 404, request(endpoint(adapter: ->(**) { raise Scimable::NotFound }), "/missing").status
    assert_equal 409, request(endpoint(adapter: ->(**) { raise Scimable::Conflict }), "/shared").status
    assert_empty @reported
  end

  def test_reporter_failure_does_not_change_response
    broken = ->(*args) { @reported << args; raise IOError, "private reporter error" }
    response = request(endpoint(on_error: broken), "/shared")
    assert_report(response, :user, :resource_operation, :fetch)
    assert_equal 1, @reported.size
    assert_equal 500, request(endpoint(on_error: nil)).status
    assert_raises(ArgumentError) { endpoint(on_error: true) }
  end

  def test_root_search_reports_only_at_discovery_boundary
    discovery = Scimable::Rack::DiscoveryEndpoint.new(authentication: @authentication,
      authorize: ->(**) { true }, users: endpoint, on_error: @reporter)
    assert_report(request(discovery, "/Schemas", token: "outage"), :discovery, :authentication)
    assert_report(request(discovery, "/.search", method: "POST", body: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"] }), :discovery, :root_search)
    assert_equal 2, @reported.size
  end
end
