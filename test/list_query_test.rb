# frozen_string_literal: true

require "minitest/autorun"
require "scimable"

class ListQueryTest < Minitest::Test
  def test_validated_query_is_immutable_and_preserves_matching_semantics
    value = +"Alice"
    query = Scimable::ListQuery.new(start_index: 2, count: 5, attribute: :user_name, value: value)
    value.replace("Bob")
    assert query.frozen?
    assert query.value.frozen?
    assert_equal "Alice", query.value
    assert query.matches?("ALICE")
    refute query.matches?(nil)
    refute query.matches?("Bob")
    exact = Scimable::ListQuery.new(start_index: 1, count: 0, attribute: :external_id, value: "Alice")
    assert exact.matches?("Alice")
    refute exact.matches?("ALICE")
  end

  def test_invalid_queries
    base = { start_index: 1, count: 100 }
    [{ start_index: 0 }, { start_index: "1" }, { count: -1 }, { count: 101 }, { count: true },
     { attribute: :tenant_key, value: "a" }, { attribute: :user_name }, { value: "a" },
     { attribute: :external_id, value: "\xFF".b.force_encoding("UTF-8") }].each do |bad|
      assert_raises(Scimable::InvalidRequest) { Scimable::ListQuery.new(**base.merge(bad)) }
    end
  end

  def test_result_requires_complete_bounded_page
    [nil, -1, 0, "1"].each do |total|
      assert_raises(ArgumentError) { Scimable::ListResult.new(rows: [{}], total_results: total) }
    end
    query = Scimable::ListQuery.new(start_index: 2, count: 3)
    rows = [{ id: "a" }, { id: "b" }]
    page = Scimable::ListResult.new(rows: rows, total_results: 3)
    rows.clear
    assert_same page, page.validate_for!(query)
    assert page.rows.frozen?
    assert_equal 2, page.rows.size
    assert_raises(TypeError) { Scimable::ListResult.new(rows: [], total_results: 3).validate_for!(query) }
    assert_raises(TypeError) { Scimable::ListResult.new(rows: [{}, {}, {}], total_results: 3).validate_for!(query) }
    assert Scimable::ListResult.new(rows: [], total_results: 10_000).validate_for!(Scimable::ListQuery.new(start_index: 1, count: 0))
  end

  def test_principal_dispatch_never_calls_resolver_and_requires_literal_authorization
    scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    principal = Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "actor")
    query = Scimable::ListQuery.new(start_index: 1, count: 0)
    policy_calls, adapter_calls = [], []
    allow = "true"
    gateway = Scimable::Provisioning.new(resolve_scope: ->(_) { flunk "Resolver called" },
      authorize: ->(**args) { policy_calls << args; allow }, adapter: ->(**args) { adapter_calls << args; :ok })
    [nil, scope, Object.new, Class.new(Scimable::AuthenticatedPrincipal).new(scope: scope, actor_ref: "actor")].each do |bad|
      assert_raises(Scimable::Unauthorized) { gateway.call_authenticated(principal: bad, operation: :list, query: query) }
    end
    assert_empty policy_calls
    assert_raises(Scimable::InvalidRequest) { gateway.call_authenticated(principal: principal, operation: :fetch, query: query) }
    assert_empty policy_calls
    assert_raises(Scimable::Forbidden) { gateway.call_authenticated(principal: principal, operation: :list, query: query) }
    assert_empty adapter_calls
    allow = true
    assert_equal :ok, gateway.call_authenticated(principal: principal, operation: :list, query: query)
    assert_same principal, policy_calls.last.fetch(:principal)
    assert_same scope, adapter_calls.last.fetch(:scope)
    assert_same query, adapter_calls.last.fetch(:query)
    refute adapter_calls.last.key?(:principal)
  end
end
