# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "minitest/autorun"
require "rack/mock"
require "scimable/rails"
require "scimable/testing/list_page"
require_relative "../scimitar/group_store"

module MountedHost
  class << self
    attr_reader :calls, :verifications, :policies

    def reset!
      @calls = []
      @verifications = []
      @policies = []
      @store = GroupsFixture::Store.new(resolve_member: ->(scope:, member_id:) { member_id == "#{scope.tenant_key}-user" })
    end

    def verify(token)
      @verifications << token
      raise IOError, "private provider exception" if token == "outage"
      return unless %w[a b readonly a-two].include?(token)
      scope = Scimable::Scope.new(tenant_key: %w[readonly a-two].include?(token) ? "a" : token,
        directory_key: token == "a-two" ? "two" : "one")
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token)
    end

    def authorize(principal:, **args)
      @policies << [principal, args]
      principal.actor_ref != "readonly" || %i[list fetch].include?(args[:operation])
    end

    def dispatch(**args)
      @calls << args
      raise IOError, "private storage exception" if args[:resource_id] == "outage"
      return { id: "different", display_name: "Wrong", member_ids: [] } if args[:resource_id] == "wrong"
      @store.call(**args)
    rescue GroupsFixture::NotFound
      raise Scimable::NotFound
    end
  end
end

class MountedApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-mount-test-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
end
MountedApplication.initialize!
MountedApplication.routes.draw do
  mount Scimable::Rails::GroupsEndpoint.new(authentication: Scimable::Authentication.new(verify: MountedHost.method(:verify)),
    authorize: MountedHost.method(:authorize), adapter: MountedHost.method(:dispatch)), at: "/identity/scim/Groups", as: :scim_groups
  get "/health", to: ->(_env) { [200, { "content-type" => "text/plain" }, ["ok"]] }
end

class GroupsMountTest < Minitest::Test
  PATH = "/identity/scim/Groups"
  WIRE = Scimable::Protocol::GroupWire

  def setup
    MountedHost.reset!
    @session = ActionDispatch::Integration::Session.new(MountedApplication)
  end

  def request(method, path = PATH, token: "a", body: nil, raw: nil, type: "application/scim+json")
    headers = { "Accept" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    if body || raw
      headers["Content-Type"] = type
      @session.public_send(method, path, params: raw || JSON.generate(body), headers: headers)
    else
      @session.public_send(method, path, headers: headers)
    end
    @session.response
  end

  def document(name = "Engineering", member = "a-user")
    { schemas: [WIRE::GROUP], displayName: name, members: [{ value: member }] }
  end

  def create(name = "Engineering", token: "a", member: "a-user")
    response = request(:post, token: token, body: document(name, member))
    assert_equal 201, response.status, response.body
    JSON.parse(response.body)
  end

  def test_rejects_unpaired_unicode_surrogate_without_dispatch
    row = create
    path = "#{PATH}/#{row.fetch('id')}"
    before = MountedHost.calls.size
    raw = %Q({"schemas":["#{WIRE::PATCH}"],"Operations":[{"op":"replace","path":"\\uDC00","value":"x"}]})
    response = request(:patch, path, raw: raw)
    assert_equal 400, response.status, response.body
    assert_equal "invalidSyntax", JSON.parse(response.body).fetch("scimType")
    assert_equal before, MountedHost.calls.size
    assert_equal row, JSON.parse(request(:get, path).body)
  end

  def test_explicit_mount_and_crud
    row = create
    path = "#{PATH}/#{row.fetch('id')}"
    assert_equal path, @session.response.headers.fetch("Location")
    assert_equal path, row.dig("meta", "location")
    assert_equal row, JSON.parse(request(:get, path).body)
    assert_equal 200, request(:put, path, body: document("Renamed")).status
    assert_equal 200, request(:patch, path, body: { schemas: [WIRE::PATCH], Operations: [{ op: "remove", path: "members" }] }).status
    assert_empty JSON.parse(@session.response.body).fetch("members")
    assert_equal 204, request(:delete, path).status
    assert_empty @session.response.body
    assert_equal 404, request(:get, path).status
    assert_equal 200, request(:get, "/health", token: nil).status
    assert_equal "ok", @session.response.body
  end

  def test_authentication_and_authorization
    [nil, "unknown", "bad token"].each do |token|
      response = request(:post, token: token, raw: "broken")
      assert_equal 401, response.status
      assert_match(/Bearer/, response.headers.fetch("WWW-Authenticate"))
    end
    assert_empty MountedHost.calls
    assert_equal 403, request(:post, token: "readonly", body: document).status
    assert_empty MountedHost.calls
    assert_equal "readonly", MountedHost.policies.last.first.actor_ref
    assert_equal 200, request(:get, token: "readonly").status
  end

  def test_scope_and_principal_are_host_attested
    row = create
    path = "#{PATH}/#{row.fetch('id')}"
    %w[b a-two].each do |token|
      assert_equal 404, request(:get, path, token: token).status
      assert_equal 404, request(:delete, path, token: token).status
      assert_equal 0, JSON.parse(request(:get, token: token).body).fetch("totalResults")
    end
    assert_equal 400, request(:post, token: "b", body: document).status
    assert_equal 200, request(:get, path).status
    principal, args = MountedHost.policies.last
    assert_equal "a", principal.actor_ref
    assert_same principal.scope, args.fetch(:scope)
  end

  def test_filter_projection_and_pagination
    row = create("Engineering")
    create("Sales")
    response = request(:get, "#{PATH}?filter=displayName%20eq%20%22engineering%22&excludedAttributes=members&count=1")
    assert_equal 200, response.status
    page = JSON.parse(response.body)
    assert_equal 1, page.fetch("totalResults")
    assert_equal [row.fetch("id")], page.fetch("Resources").map { |item| item.fetch("id") }
    refute page.fetch("Resources").first.key?("members")
    assert_equal 0, JSON.parse(request(:get, "#{PATH}?count=0").body).fetch("itemsPerPage")
  end

  def test_invalid_input_never_dispatches
    row = create
    path = "#{PATH}/#{row.fetch('id')}"
    count = MountedHost.calls.size
    assert_equal 400, request(:put, path, body: document.merge(id: "other")).status
    assert_equal 400, request(:post, raw: '{"schemas":[],"schemas":[]}').status
    assert_equal 400, request(:post, raw: "x" * (WIRE::MAX_BODY + 1)).status
    assert_equal 400, request(:post, body: document, type: "text/plain").status
    assert_equal 400, request(:get, "#{PATH}?count=1&count=2").status
    assert_equal 400, request(:delete, "#{path}?id=other").status
    assert_equal count, MountedHost.calls.size
  end

  def test_errors_are_scim_and_sanitized
    [request(:get, token: "outage"), request(:get, "#{PATH}/outage"), request(:get, "#{PATH}/wrong")].each do |response|
      assert_equal 500, response.status, response.body
      assert_equal "application/scim+json", response.media_type
      assert_includes response.headers.fetch("Cache-Control"), "no-store"
      assert_equal "500", JSON.parse(response.body).fetch("status")
      refute_includes response.body, "private"
      refute_includes response.body, "different"
    end
  end

  def test_token_is_verified_once_per_request
    create
    assert_equal ["a"], MountedHost.verifications
    request(:get)
    assert_equal %w[a a], MountedHost.verifications
  end

  def test_external_ids_are_explicitly_opted_in
    adapter = ->(query:, **) { Scimable::Testing::ListPage.groups(query, [{ id: "group", display_name: "Group", member_ids: [], external_id: "EXT" }]) }
    options = { authentication: Scimable::Authentication.new(verify: MountedHost.method(:verify)),
      authorize: MountedHost.method(:authorize), adapter: adapter }
    [false, true].each do |enabled|
      endpoint = Scimable::Rails::GroupsEndpoint.new(**options, external_ids: enabled)
      request = Rack::MockRequest.new(endpoint)
      response = request.get("/", "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH)
      assert_equal 200, response.status
      assert_equal enabled, JSON.parse(response.body).fetch("Resources").first.key?("externalId")
      response = request.get("/?filter=externalId%20eq%20%22EXT%22", "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH)
      assert_equal(enabled ? 200 : 400, response.status)
    end
  end

  def test_invalid_group_attributes_never_reach_host
    calls = []
    endpoint = Scimable::Rails::GroupsEndpoint.new(
      authentication: Scimable::Authentication.new(verify: MountedHost.method(:verify)),
      authorize: MountedHost.method(:authorize),
      adapter: ->(**args) { calls << args; { id: "group", display_name: "Group", member_ids: [] } },
      external_ids: true
    )
    client = Rack::MockRequest.new(endpoint)
    headers = { "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH, "CONTENT_TYPE" => "application/scim+json" }
    invalid = [document(nil), document(" "), document("x" * 1025), document("bad\nname"),
      document("Group", "../other"), document("Group", ""), document.merge(externalId: 123), document.merge(externalId: " ")]
    invalid.each do |body|
      response = client.post("/", **headers, input: JSON.generate(body))
      assert_equal 400, response.status, response.body
    end
    operations = [
      { op: "replace", path: "displayName", value: false },
      { op: "replace", path: "externalId", value: [] },
      { op: "add", path: "members", value: [{ value: "a/b" }] },
      { op: "remove", path: 'members[value eq "../x"]' },
      { op: "replace", value: { displayName: "" } }
    ]
    operations.each do |operation|
      response = client.patch("/group", **headers, input: JSON.generate(schemas: [WIRE::PATCH], Operations: [operation]))
      assert_equal 400, response.status, response.body
    end
    assert_empty calls
    assert_empty MountedHost.policies
  end

  def test_invalid_group_snapshots_fail_closed
    invalid = [
      { id: "group", display_name: "", member_ids: [] },
      { id: "group", display_name: "Group", member_ids: ["../other"] },
      { id: "group", display_name: "Group", member_ids: ["user", "user"] },
      { id: "group", display_name: "Group", member_ids: [], external_id: " " }
    ]
    invalid.each do |row|
      endpoint = Scimable::Rails::GroupsEndpoint.new(
        authentication: Scimable::Authentication.new(verify: MountedHost.method(:verify)),
        authorize: MountedHost.method(:authorize),
        adapter: ->(operation:, **) { operation == :list ? Scimable::ListResult.new(rows: [row], total_results: 1) : row }, external_ids: true
      )
      client = Rack::MockRequest.new(endpoint)
      ["/group", "/?excludedAttributes=members"].each do |path|
        response = client.get(path, "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH)
        assert_equal 500, response.status, response.body
        refute_includes response.body, "../other"
      end
    end
  end

  def test_no_implicit_mount_or_global_scimitar
    refute defined?(Scimitar)
    refute MountedApplication.routes.routes.any? { |r| r.path.spec.to_s.include?("/scim/v2/Users") }
    assert_raises(ArgumentError) { Scimable::Rails::GroupsEndpoint.new(authentication: nil, authorize: -> {}, adapter: -> {}) }
  end
end
