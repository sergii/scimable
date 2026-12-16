# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"

class RackApplicationTest < Minitest::Test
  def setup
    @calls = []
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: token) if token == "allowed"
    })
    @policy = ->(principal:, scope:, **) { principal.scope.equal?(scope) }
    @discovery_policy = ->(principal:) { principal.scope.equal?(@scope) }
    @users = { authorize: @policy, adapter: adapter(:user) }
    @groups = { authorize: @policy, adapter: adapter(:group) }
  end

  def adapter(type)
    ->(scope:, operation:, resource_id:, payload:, query:) do
      @calls << [type, scope, operation, resource_id, payload]
      row = if type == :user
        { id: "shared", user_name: "Ada", active: true, group_ids: [] }
      else
        { id: "shared", display_name: "Team", member_ids: [] }
      end
      case operation
      when :fetch then resource_id == "shared" ? row : raise(Scimable::NotFound)
      when :list then Scimable::ListResult.new(rows: query.count.zero? || query.start_index > 1 ? [] : [row], total_results: 1)
      when :create then payload.merge(id: "new")
      when :patch then Scimable::UserData.apply_patch(row, payload)
      else raise "Unexpected operation"
      end
    end
  end

  def application(**options)
    Scimable::Rack::Application.new(authentication: @authentication, authorize_discovery: @discovery_policy,
      users: @users, groups: @groups, **options)
  end

  def request(app, path, method: "GET", mount: "/scim/v2", token: "allowed", input: nil)
    options = { "SCRIPT_NAME" => mount }
    options["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    if input
      options["CONTENT_TYPE"] = "application/scim+json"
      options[:input] = JSON.generate(input)
    end
    ::Rack::MockRequest.new(::Rack::Lint.new(app)).request(method, path, options)
  end

  def document(response, status = 200)
    assert_equal status, response.status, response.body
    assert_equal "no-store", response["cache-control"]
    JSON.parse(response.body)
  end

  def test_mount_root_and_nonstandard_prefix
    app = application
    ["", "/internal/scim/v2"].each do |mount|
      user = document(request(app, "/Users/shared", mount: mount))
      group = document(request(app, "/Groups/shared", mount: mount))
      assert_equal "#{mount}/Users/shared", user.dig("meta", "location")
      assert_equal "#{mount}/Groups/shared", group.dig("meta", "location")
      assert_equal "Ada", user.fetch("userName")
      assert_equal "Team", group.fetch("displayName")
    end
    assert @calls.all? { |call| call[1].equal?(@scope) }
  end

  def test_collection_and_search_routing
    app = application
    assert_equal 1, document(request(app, "/Users?count=0")).fetch("totalResults")
    assert_equal 1, document(request(app, "/Groups/")).fetch("totalResults")
    search = { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], count: 1 }
    assert_equal 1, document(request(app, "/Users/.search", method: "POST", input: search)).fetch("totalResults")
    root = document(request(app, "/.search", method: "POST", input: search))
    assert_equal 2, root.fetch("totalResults")
    assert_equal 1, root.fetch("Resources").size
  end

  def test_bounded_root_get_matches_post_and_preserves_projection_and_page
    app = application
    post = document(request(app, "/.search", method: "POST", input: {
      schemas: [Scimable::Protocol::SearchRequest::SCHEMA], filter: "id pr",
      count: 1, startIndex: 2, attributes: ["id", "meta.resourceType"]
    }))
    get = document(request(app, "/?filter=id%20pr&count=1&startIndex=2&attributes=id,meta.resourceType"))
    assert_equal post, get
    assert_equal 2, get.fetch("totalResults")
    assert_equal 2, get.fetch("startIndex")
    assert_equal "Group", get.fetch("Resources").first.dig("meta", "resourceType")
    assert_equal 2, document(request(app, "/?filter=ID%20PR")).fetch("Resources").size
    assert_equal 1, document(request(app, "/?filter=meta.resourceType%20eq%20%22User%22")).fetch("totalResults")
    assert_empty document(request(app, "/?count=0")).fetch("Resources")
    assert @calls.all? { |call| call[1].equal?(@scope) }
  end

  def test_root_get_rejects_unsupported_filter_and_authorization
    app = application
    assert_equal "invalidFilter", document(request(app, "/?filter=userName%20pr"), 400).fetch("scimType")
    document(request(app, "/?count=1&count=2"), 400)
    document(request(app, "/?unknown=true"), 400)
    document(request(app, "/?filter=id%20pr", token: nil), 401)
    document(request(app, "/", method: "POST"), 405)
    assert_empty @calls
    denied = application(groups: @groups.merge(authorize: ->(**) { false }))
    document(request(denied, "/?filter=id%20pr"), 403)
    assert @calls.all? { |call| call[0] == :user && call[1].equal?(@scope) }
    document(request(application(route_scope: Scimable::Scope.new(tenant_key: "tenant", directory_key: "foreign")),
      "/?filter=id%20pr"), 403)
  end

  def test_discovery_and_prefix_boundaries
    app = application
    resources = document(request(app, "/ResourceTypes")).fetch("Resources")
    assert_equal %w[Group User], resources.map { |row| row.fetch("id") }.sort
    ["/UsersOther", "/GroupsExtra", "/users", "/Users/extra/path"].each do |path|
      document(request(app, path), 404)
    end
    assert_empty @calls
  end

  def test_capability_registry_matches_mount_and_conservative_discovery
    [
      [@users, nil, { "User" => ["userName"] }],
      [nil, @groups.merge(external_ids: true), { "Group" => ["displayName", "externalId"] }],
      [@users.merge(external_ids: true, enterprise_attributes: true, profile_attributes: true), @groups,
        { "User" => ["userName", "externalId"], "Group" => ["displayName"] }]
    ].each do |users, groups, expected|
      app = application(users: users, groups: groups)
      assert_equal expected, app.capabilities.equality_filter_attributes
      types = document(request(app, "/ResourceTypes")).fetch("Resources")
      assert_equal expected.keys, types.map { |row| row.fetch("id") }
      config = document(request(app, "/ServiceProviderConfig"))
      assert_equal({ "supported" => false }, config.fetch("patch"))
      assert_equal({ "supported" => false, "maxResults" => 0 }, config.fetch("filter"))
      assert_equal({ "supported" => false, "maxOperations" => 0, "maxPayloadSize" => 0 }, config.fetch("bulk"))
      %w[changePassword sort etag].each { |name| assert_equal({ "supported" => false }, config.fetch(name)) }
      assert_equal "/scim/v2/ServiceProviderConfig", config.dig("meta", "location")
      document(request(app, "/ServiceProviderConfig", token: nil), 401)
    end
    assert_empty @calls
  end

  def test_authentication_and_authorization_are_not_bypassed
    app = application
    ["/Users", "/Groups/shared", "/ResourceTypes", "/UsersOther"].each do |path|
      document(request(app, path, token: nil), 401)
    end
    denied = application(users: @users.merge(authorize: ->(**) { false }))
    document(request(denied, "/Users/shared"), 403)
    assert_empty @calls
  end

  def test_create_and_location
    app = application
    response = request(app, "/Users", method: "POST", input: {
      schemas: ["urn:ietf:params:scim:schemas:core:2.0:User"], userName: "New"
    })
    assert_equal "/scim/v2/Users/new", response["location"]
    assert_equal "new", document(response, 201).fetch("id")
  end

  def test_disabled_resources_and_invalid_configuration
    app = application(groups: nil)
    document(request(app, "/Groups"), 404)
    assert_equal ["User"], document(request(app, "/ResourceTypes")).fetch("Resources").map { |row| row.fetch("id") }
    assert_raises(ArgumentError) { application(users: nil, groups: nil) }
    assert_raises(ArgumentError) { application(users: @users.merge(authentication: @authentication)) }
  end

  def test_group_projection_mount_mismatch_fails_closed
    app = application(users: @users.merge(groups_path: "/scim/v2/Groups"))
    assert_equal [], document(request(app, "/Users/shared")).fetch("groups")
    @calls.clear
    document(request(app, "/Users/shared", mount: "/other"), 500)
    assert_empty @calls
  end

  def test_configured_route_scope_matches_both_keys
    same_binding = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    app = application(route_scope: same_binding)
    document(request(app, "/Users/shared"))
    document(request(app, "/Groups/shared"))
    document(request(app, "/ResourceTypes"))
    @calls.clear

    [Scimable::Scope.new(tenant_key: "other", directory_key: "directory"),
     Scimable::Scope.new(tenant_key: "tenant", directory_key: "other")].each do |scope|
      denied = application(route_scope: scope, authorize_discovery: ->(**) { flunk "Unexpected discovery authorization" },
        users: @users.merge(authorize: ->(**) { flunk "Unexpected user authorization" }),
        groups: @groups.merge(authorize: ->(**) { flunk "Unexpected group authorization" }))
      ["/Users/shared", "/Groups/shared", "/ResourceTypes", "/Schemas", "/Unknown"].each do |path|
        document(request(denied, path), 403)
      end
      search = { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"] }
      ["/.search", "/Users/.search", "/Groups/.search"].each do |path|
        document(request(denied, path, method: "POST", input: search), 403)
      end
      document(request(denied, "/Users", token: nil), 401)
    end
    assert_empty @calls
  end

  def test_route_binding_does_not_trust_headers
    denied = application(route_scope: Scimable::Scope.new(tenant_key: "tenant", directory_key: "other"))
    response = ::Rack::MockRequest.new(::Rack::Lint.new(denied)).get("/Users/shared",
      "SCRIPT_NAME" => "/scim/v2", "HTTP_AUTHORIZATION" => "Bearer allowed",
      "HTTP_X_TENANT_ID" => "tenant", "HTTP_X_DIRECTORY_ID" => "directory", "HTTP_USER_AGENT" => "Okta")
    document(response, 403)
    assert_empty @calls
  end

  def test_route_binding_rejects_invalid_configuration
    [false, {}, "tenant"].each do |scope|
      assert_raises(ArgumentError) { application(route_scope: scope) }
    end
  end

  def test_compatibility_profile_is_credential_bound_not_header_selected
    profiles = { "strict" => :strict_rfc, "entra" => :entra_id, "okta" => :okta, "legacy" => :legacy }
    auth = Scimable::Authentication.new(verify: ->(token) {
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: token, compatibility_profile: profiles.fetch(token)) if profiles.key?(token)
    })
    app = application(authentication: auth)
    patch = { schemas: ["urn:ietf:params:scim:api:messages:2.0:PatchOp"], Operations: [{ op: "Replace", path: "active", value: "False" }] }
    %w[strict okta].each do |token|
      response = ::Rack::MockRequest.new(::Rack::Lint.new(app)).request("PATCH", "/Users/shared",
        "SCRIPT_NAME" => "/scim/v2", "HTTP_AUTHORIZATION" => "Bearer #{token}",
        "HTTP_USER_AGENT" => "Microsoft Entra ID", "HTTP_X_SCIM_PROFILE" => "entra_id",
        "CONTENT_TYPE" => "application/scim+json", input: JSON.generate(patch))
      assert_equal "invalidValue", document(response, 400).fetch("scimType")
    end
    assert_empty @calls
    %w[entra legacy].each do |token|
      result = document(request(app, "/Users/shared", method: "PATCH", token: token, input: patch))
      assert_equal false, result.fetch("active")
    end
    patch[:Operations].first[:value] = false
    assert_equal false, document(request(app, "/Users/shared", method: "PATCH", token: "strict", input: patch)).fetch("active")
  end

  def test_root_search_rejects_profile_change_during_reauthentication
    profiles = %i[strict_rfc entra_id]
    auth = Scimable::Authentication.new(verify: ->(token) {
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: token, compatibility_profile: profiles.shift)
    })
    app = application(authentication: auth)
    search = { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"] }
    document(request(app, "/.search", method: "POST", input: search), 403)
    assert_empty @calls
  end

  def test_caller_environment_is_preserved
    app = application
    env = ::Rack::MockRequest.env_for("/Users/shared", "SCRIPT_NAME" => "/scim/v2", "HTTP_AUTHORIZATION" => "Bearer allowed")
    original = env.dup
    status, = app.call(env)
    assert_equal 200, status
    assert_equal original, env
  end
end
