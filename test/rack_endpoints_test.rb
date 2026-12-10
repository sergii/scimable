# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"
require "scimable/testing/list_page"
require "scimable/rails"

class RackEndpointsTest < Minitest::Test
  User = Scimable::Protocol::UserWire
  Group = Scimable::Protocol::GroupWire
  PREFIX = "/scim/v2"

  def setup
    @calls = []
    @policies = []
    @tokens = []
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "b", directory_key: "one")
    auth = Scimable::Authentication.new(verify: lambda do |token|
      @tokens << token
      raise IOError, "private verifier failure" if token == "outage"
      scope = { "a" => @scope, "b" => @other, "readonly" => @scope }[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if scope
    end)
    authorize = lambda do |principal:, **args|
      @policies << [principal, args]
      principal.actor_ref != "readonly" || %i[list fetch].include?(args.fetch(:operation))
    end
    @rows = {
      user: { @scope => [{ "id" => "shared", "userName" => "Alice", "active" => false }, { "id" => "second", "userName" => "Bob", "active" => true }],
              @other => [{ "id" => "shared", "userName" => "Other", "active" => true }] },
      group: { @scope => [{ id: "shared", display_name: "Engineering", member_ids: ["shared"] }],
               @other => [{ id: "shared", display_name: "Other group", member_ids: [] }] }
    }
    @users = Scimable::Rack::UsersEndpoint.new(authentication: auth, authorize: authorize, adapter: adapter(:user))
    @groups = Scimable::Rack::GroupsEndpoint.new(authentication: auth, authorize: authorize, adapter: adapter(:group))
    @discovery = Scimable::Rack::DiscoveryEndpoint.new(authentication: auth, authorize: ->(principal:) { true }, users: @users, groups: @groups)
  end

  def adapter(type)
    lambda do |scope:, operation:, resource_id:, payload:, query:|
      @calls << [type, scope, operation, resource_id, payload, query]
      raise IOError, "private adapter failure" if resource_id == "outage"
      id_key = type == :user ? "id" : :id
      rows = @rows.fetch(type).fetch(scope)
      row = rows.find { |item| item.fetch(id_key) == resource_id }
      case operation
      when :list then Scimable::Testing::ListPage.public_send(type == :user ? :users : :groups, query, rows)
      when :fetch then row || raise(Scimable::NotFound)
      when :create
        created = payload.merge(id_key => "created")
        rows << created
        created
      when :replace, :patch
        raise Scimable::NotFound unless row
        changed = if type == :user
          operation == :patch ? User.apply_patch(row, payload) : User.apply_replacement(row, payload)
        else
          planner = Scimable::GroupChanges.new(resolve_member: ->(**) { true })
          planner.public_send(operation, scope: scope, original: row, payload: payload)
        end
        rows[rows.index(row)] = changed
        changed
      when :remove
        raise Scimable::NotFound unless row
        rows.delete(row)
      else raise "Unknown operation"
      end
    end
  end

  def request(endpoint, method, path = "/", token: "a", raw: nil, body: nil)
    mount = endpoint.equal?(@users) ? "#{PREFIX}/Users" : endpoint.equal?(@groups) ? "#{PREFIX}/Groups" : PREFIX
    options = { "SCRIPT_NAME" => mount }
    options["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    if raw || body
      options["CONTENT_TYPE"] = "application/scim+json"
      options[:input] = raw || JSON.generate(body)
    end
    response = ::Rack::MockRequest.new(::Rack::Lint.new(endpoint)).request(method, path, options)
    assert_equal "no-store", response["cache-control"]
    response
  end

  def document(response, status)
    assert_equal status, response.status, response.body
    assert_equal "application/scim+json", response["content-type"]
    JSON.parse(response.body)
  end

  def test_namespace_compatibility_and_no_rails_dependency
    assert_same Scimable::Rack, Scimable::Rails
    assert_equal "Scimable::Rack::UsersEndpoint", @users.class.name
    refute Gem.loaded_specs.key?("railties")
    refute Gem.loaded_specs.key?("activerecord")
  end

  def test_scoped_fetch_with_colliding_ids
    assert_equal "Alice", document(request(@users, "GET", "/shared"), 200).fetch("userName")
    assert_equal "Other", document(request(@users, "GET", "/shared", token: "b"), 200).fetch("userName")
    assert_same @scope, @calls.first[1]
    assert_same @other, @calls.last[1]
  end

  def test_list_filter_pagination_and_count_zero
    response = document(request(@users, "GET", '/?filter=userName%20eq%20%22ALICE%22&count=1'), 200)
    assert_equal 1, response.fetch("totalResults")
    assert_equal ["shared"], response.fetch("Resources").map { |row| row.fetch("id") }
    response = document(request(@users, "GET", "/?count=0"), 200)
    assert_equal 2, response.fetch("totalResults")
    assert_empty response.fetch("Resources")
    response = document(request(@users, "GET", "/?startIndex=2&count=1"), 200)
    assert_equal ["second"], response.fetch("Resources").map { |row| row.fetch("id") }
  end

  def test_create_patch_and_delete_user
    created = request(@users, "POST", body: { schemas: [User::USER], userName: "New" })
    assert_equal "#{PREFIX}/Users/created", created["location"]
    assert_equal "created", document(created, 201).fetch("id")
    updated = document(request(@users, "PATCH", "/created", body: { schemas: [User::PATCH], Operations: [{ op: "replace", path: "active", value: false }] }), 200)
    assert_equal false, updated.fetch("active")
    deleted = request(@users, "DELETE", "/created")
    assert_equal 204, deleted.status
    assert_empty deleted.body
    assert_equal 404, request(@users, "GET", "/created").status
  end

  def test_group_patch_and_scope
    updated = document(request(@groups, "PATCH", "/shared", body: { schemas: [Group::PATCH], Operations: [{ op: "replace", path: "displayName", value: "Platform" }] }), 200)
    assert_equal "Platform", updated.fetch("displayName")
    other = document(request(@groups, "GET", "/shared", token: "b"), 200)
    assert_equal "Other group", other.fetch("displayName")
  end

  def test_discovery_and_root_search
    schema = document(request(@discovery, "GET", "/Schemas"), 200)
    assert_equal 2, schema.fetch("totalResults")
    response = document(request(@discovery, "POST", "/.search", body: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], count: 2 }), 200)
    assert_equal 3, response.fetch("totalResults")
    assert_equal 2, response.fetch("itemsPerPage")
  end

  def test_unauthorized_forbidden_and_invalid_requests_never_dispatch
    [nil, "unknown"].each do |token|
      response = request(@users, "GET", token: token)
      assert_equal 401, response.status
      assert_match(/Bearer/, response["www-authenticate"])
    end
    assert_equal 403, request(@users, "DELETE", "/shared", token: "readonly").status
    assert_equal 400, request(@users, "GET", "/?count=1&count=2").status
    assert_empty @calls
  end

  def test_duplicate_json_and_invalid_surrogates_never_dispatch
    [@users, @groups].each do |endpoint|
      ['{"a":1,"a":2}', '{"nested":{"a":1,"a":2}}', '{"x":"\uDC00"}'].each do |raw|
        error = document(request(endpoint, "POST", raw: raw), 400)
        assert_equal "invalidSyntax", error.fetch("scimType")
      end
    end
    assert_empty @calls
  end

  def test_unexpected_failures_are_redacted
    [request(@users, "GET", "/outage"), request(@groups, "GET", token: "outage"), request(@discovery, "GET", "/Schemas", token: "outage")].each do |response|
      error = document(response, 500)
      assert_equal "Internal provisioning error", error.fetch("detail")
      refute_match(/private|outage/, response.body)
    end
  end

  def test_large_directory_only_returns_requested_page
    queries = []
    total = 100_000
    auth = Scimable::Authentication.new(verify: ->(_) { Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "a") })
    endpoint = Scimable::Rack::UsersEndpoint.new(authentication: auth, authorize: ->(**) { true }, adapter: lambda do |scope:, query:, **|
      assert_same @scope, scope
      assert_instance_of Scimable::ListQuery, query
      queries << query
      if query.attribute
        assert_equal :user_name, query.attribute
        assert_equal "alice", query.value
        Scimable::ListResult.new(rows: [{ "id" => "only", "userName" => "Alice", "active" => true }], total_results: 1)
      else
        assert_equal 0, query.count
        Scimable::ListResult.new(rows: [], total_results: total)
      end
    end)
    response = document(request(endpoint, "GET", '/?filter=userName%20eq%20%22alice%22'), 200)
    assert_equal ["only"], response.fetch("Resources").map { |row| row.fetch("id") }
    response = document(request(endpoint, "GET", "/?count=0"), 200)
    assert_equal total, response.fetch("totalResults")
    assert_empty response.fetch("Resources")
    assert_equal 2, queries.size
  end

  def test_root_search_counts_all_types_and_fetches_only_requested_pages
    response = document(request(@discovery, "POST", "/.search", body: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], startIndex: 2, count: 2 }), 200)
    assert_equal 3, response.fetch("totalResults")
    assert_equal ["User", "Group"], response.fetch("Resources").map { |row| row.dig("meta", "resourceType") }
    assert_equal [[:user, 1, 0], [:group, 1, 0], [:user, 2, 1], [:group, 1, 1]], @calls.map { |type, _, _, _, _, query| [type, query.start_index, query.count] }
    @calls.clear
    response = document(request(@discovery, "POST", "/.search", body: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], startIndex: 3, count: 1 }), 200)
    assert_equal ["Group"], response.fetch("Resources").map { |row| row.dig("meta", "resourceType") }
    assert_equal [[:user, 1, 0], [:group, 1, 0], [:group, 1, 1]], @calls.map { |type, _, _, _, _, query| [type, query.start_index, query.count] }
  end

  def test_malformed_adapter_pages_fail_closed
    auth = Scimable::Authentication.new(verify: ->(_) { Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "a") })
    row = { "id" => "shared", "userName" => "Alice", "active" => true }
    [[], Scimable::ListResult.new(rows: [], total_results: 1), Scimable::ListResult.new(rows: [row, row], total_results: 2), Scimable::ListResult.new(rows: [row.merge("userName" => "Other")], total_results: 1)].each do |bad|
      endpoint = Scimable::Rack::UsersEndpoint.new(authentication: auth, authorize: ->(**) { true }, adapter: ->(**) { bad })
      assert_equal 500, request(endpoint, "GET", '/?filter=userName%20eq%20%22alice%22').status
    end
  end

end
