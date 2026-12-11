# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"

class RackGenericFilterTest < Minitest::Test
  P = Scimable::Protocol

  def setup
    @scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    @other = Scimable::Scope.new(tenant_key: "a", directory_key: "two")
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      scope = { "a" => @scope, "other" => @other }[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if scope
    })
    @policy_calls = []
    @legacy_calls = []
    @filter_calls = []
    @policy = ->(**args) { @policy_calls << args; true }
    @legacy = ->(**args) {
      @legacy_calls << args
      Scimable::ListResult.new(rows: [], total_results: 0)
    }
    @user_rows = {
      @scope => [{ id: "same", user_name: "Ada", active: true }, { id: "u2", user_name: "Adam", active: false }],
      @other => [{ id: "same", user_name: "Foreign", active: true }]
    }
    @group_rows = {
      @scope => [{ id: "g1", display_name: "Team", member_ids: ["same", "u2"] }, { id: "g2", display_name: "Other", member_ids: [] }],
      @other => [{ id: "g1", display_name: "Foreign", member_ids: [] }]
    }
  end

  # Test-only bounded fixture adapter. Production adapters must execute scoped
  # queries in storage and return a consistent total and page.
  def fixture_adapter(type, rows)
    ->(**args) do
      @filter_calls << args
      query = args.fetch(:query)
      raise TypeError unless args.fetch(:operation) == :list && args.fetch(:payload).nil? &&
        args.fetch(:resource_id).nil? && query.instance_of?(Scimable::FilterListQuery) && query.resource_type == type
      selected = rows.fetch(args.fetch(:scope)).select do |row|
        document = if type == "User"
          { "id" => row.fetch(:id), "userName" => row.fetch(:user_name), "active" => row.fetch(:active) }
        else
          { "id" => row.fetch(:id), "displayName" => row.fetch(:display_name),
            "members" => row.fetch(:member_ids).map { |id| { "value" => id } } }
        end
        query.plan.match?(document)
      end
      page = selected.slice(query.start_index - 1, query.count) || []
      Scimable::ListResult.new(rows: page, total_results: selected.size)
    end
  end

  def app(users: {}, groups: {}, policy: @policy)
    Scimable::Rack::Application.new(authentication: @authentication, authorize_discovery: ->(**) { true },
      users: { authorize: policy, adapter: @legacy }.merge(users),
      groups: { authorize: policy, adapter: @legacy }.merge(groups))
  end

  def request(application, path, token: "a", method: "GET", input: nil)
    options = { "SCRIPT_NAME" => "/scim/v2" }
    options["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    if input
      options["CONTENT_TYPE"] = "application/scim+json"
      options[:input] = JSON.generate(input)
    end
    response = ::Rack::MockRequest.new(::Rack::Lint.new(application)).request(method, path, options)
    [response.status, JSON.parse(response.body)]
  end

  def get(application, resource, filter, **params)
    request(application, "/#{resource}?#{URI.encode_www_form({ filter: filter }.merge(params))}")
  end

  def test_user_get_and_search_use_same_scoped_bound_contract
    application = app(users: { filter_adapter: fixture_adapter("User", @user_rows) })
    status, body = get(application, "Users", 'userName sw "ad" and active eq true', attributes: "id")
    assert_equal 200, status
    assert_equal 1, body.fetch("totalResults")
    assert_equal ["same"], body.fetch("Resources").map { |row| row.fetch("id") }
    refute body.fetch("Resources").first.key?("active")
    status, body = request(application, "/Users/.search", method: "POST", input: {
      schemas: [P::SearchRequest::SCHEMA], filter: 'userName sw "ad"', startIndex: 2, count: 1
    })
    assert_equal 200, status
    assert_equal 2, body.fetch("totalResults")
    assert_equal ["u2"], body.fetch("Resources").map { |row| row.fetch("id") }
    status, body = get(application, "Users", 'userName sw "ad"', count: 0)
    assert_equal 200, status
    assert_equal 2, body.fetch("totalResults")
    assert_empty body.fetch("Resources")
    assert_empty @legacy_calls
    assert @filter_calls.all? { |args| args.fetch(:scope).equal?(@scope) && args.fetch(:query).frozen? }
    assert @policy_calls.all? { |args| args.fetch(:principal).scope.equal?(@scope) && args.fetch(:query).instance_of?(Scimable::FilterListQuery) }
  end

  def test_group_value_path_and_scope_are_not_inferred_from_resource_id
    application = app(groups: { filter_adapter: fixture_adapter("Group", @group_rows) })
    status, body = get(application, "Groups", 'members[value eq "same"] and displayName sw "Te"')
    assert_equal 200, status
    assert_equal ["g1"], body.fetch("Resources").map { |row| row.fetch("id") }
    query = URI.encode_www_form(filter: 'members[value eq "same"]')
    status, body = request(application, "/Groups?#{query}", token: "other")
    assert_equal 200, status
    assert_empty body.fetch("Resources")
    assert_equal 0, body.fetch("totalResults")
    assert_equal [@scope, @other], @filter_calls.map { |args| args.fetch(:scope) }
  end

  def test_disabled_or_missing_filter_stays_on_legacy_contract
    application = app(users: { filter_adapter: fixture_adapter("User", @user_rows) })
    assert_equal 200, request(application, "/Users").first
    assert_equal 200, get(application, "Groups", 'displayName eq "Team"').first
    assert_equal 400, get(application, "Groups", 'displayName sw "Te"').first
    assert @legacy_calls.all? { |args| args.fetch(:query).instance_of?(Scimable::ListQuery) }
    assert_empty @filter_calls
    assert_equal ["User"], application.capabilities.generic_filter_resource_types
    status, body = request(application, "/ServiceProviderConfig")
    assert_equal 200, status
    assert_equal({ "supported" => false, "maxResults" => 0 }, body.fetch("filter"))
    assert_raises(ArgumentError) { app(users: { filter_adapter: false }) }
  end

  def test_invalid_filters_and_authorization_never_dispatch_to_storage
    application = app(users: { filter_adapter: fixture_adapter("User", @user_rows) })
    ['active eq "true"', 'externalId pr', 'emails[type eq "work"]', 'userName eq'].each do |filter|
      status, body = get(application, "Users", filter)
      assert_equal 400, status
      assert_equal "invalidFilter", body.fetch("scimType")
    end
    assert_equal 401, request(application, "/Users?filter=active%20pr", token: nil).first
    denied = app(users: { filter_adapter: fixture_adapter("User", @user_rows) }, policy: ->(**) { false })
    assert_equal 403, get(denied, "Users", 'active pr').first
    assert_empty @filter_calls
    assert_empty @legacy_calls
  end

  def test_bad_adapter_page_or_nonmatching_resource_fails_closed
    row = @user_rows.fetch(@scope).last
    [Scimable::ListResult.new(rows: [row], total_results: 1),
      Scimable::ListResult.new(rows: [], total_results: 1),
      { rows: [], total_results: 0 }].each do |result|
      application = app(users: { filter_adapter: ->(**) { result } })
      status, body = get(application, "Users", 'active eq true', attributes: "id")
      assert_equal 500, status
      assert_equal "Internal provisioning error", body.fetch("detail")
      refute body.key?("Resources")
    end
    assert_empty @legacy_calls
  end
end
