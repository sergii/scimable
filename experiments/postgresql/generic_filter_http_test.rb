# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require_relative "adapter"

class PostgreSQLGenericFilterHttpTest < Minitest::Test
  P = Scimable::Protocol

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @scopes = { "a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "a2" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one") }
    @connections = 0
    @transaction = PostgresReferenceTransaction.new(connection_factory: -> {
      @connections += 1
      PG.connect(ENV.fetch("SCIM_LAB_APP_URL"))
    })
    @auth = Scimable::Authentication.new(verify: ->(token) {
      scope = @scopes[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if scope
    })
    @policy = ->(principal:, scope:, **) { principal.scope.equal?(scope) }
    @users = [
      { "id" => "u1", "userName" => "Straße", "active" => true },
      { "id" => "u2", "userName" => "100%_literal", "active" => false },
      { "id" => "u3", "userName" => "O'Reilly", "active" => true }
    ]
    @groups = [
      { "id" => "g1", "displayName" => "Team", "members" => [{ "value" => "u1" }, { "value" => "u2" }] },
      { "id" => "g2", "displayName" => "Empty", "members" => [] },
      { "id" => "g3", "displayName" => "Other", "members" => [{ "value" => "u3" }] }
    ]
    @scopes.each_with_index do |(_token, scope), index|
      keys = [scope.tenant_key, scope.directory_key]
      @users.each do |row|
        name = index.zero? ? row.fetch("userName") : "Foreign #{index} #{row.fetch('userName')}"
        @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,$3,$4,$5,$6)",
          keys + [row.fetch("id"), name, name.downcase(:fold), row.fetch("active")])
      end
      @groups.each do |row|
        name = index.zero? ? row.fetch("displayName") : "Foreign #{index} #{row.fetch('displayName')}"
        @admin.exec_params("INSERT INTO scim_lab.groups VALUES ($1,$2,$3,$4,$5)", keys + [row.fetch("id"), name, name.downcase(:fold)])
        members = index.zero? ? row.fetch("members") : [{ "value" => "u3" }]
        members.each do |member|
          @admin.exec_params("INSERT INTO scim_lab.memberships VALUES ($1,$2,$3,$4)", keys + [row.fetch("id"), member.fetch("value")])
        end
      end
    end
    @registry = P::BuiltInSchemas.registry(users: { external_ids: false, profile_attributes: false,
      enterprise_attributes: false, groups_path: nil }, groups: { external_ids: false })
  end

  def teardown
    @admin&.close
  end

  def application(users: nil, policy: @policy)
    users ||= PostgresReferenceAdapter.new(transaction: @transaction, kind: :users)
    groups = PostgresReferenceAdapter.new(transaction: @transaction, kind: :groups)
    Scimable::Rack::Application.new(authentication: @auth, authorize_discovery: ->(**) { true },
      users: { authorize: policy, adapter: users, filter_adapter: users },
      groups: { authorize: policy, adapter: groups, filter_adapter: groups })
  end

  def request(app, path, token: "a", method: "GET", input: nil)
    options = { "SCRIPT_NAME" => "/scim" }
    options["HTTP_AUTHORIZATION"] = "Bearer #{token}" if token
    if input
      options["CONTENT_TYPE"] = "application/scim+json"
      options[:input] = JSON.generate(input)
    end
    before = @connections
    response = ::Rack::MockRequest.new(::Rack::Lint.new(app)).request(method, path, options)
    [response.status, JSON.parse(response.body), @connections - before]
  end

  def search(app, resource, filter, token: "a", **params)
    request(app, "/#{resource}s?#{URI.encode_www_form({ filter: filter }.merge(params))}", token: token)
  end

  def assert_differential(app, resource, filters, rows)
    compiler = P::Filter::Compiler.new(registry: @registry, resource_type: resource)
    filters.each do |filter|
      plan = compiler.compile(filter)
      expected = rows.select { |row| plan.match?(row) }.map { |row| row.fetch("id") }.sort
      [[1, 100], [2, 1], [1, 0], [expected.size + 1, 1]].each do |start, count|
        status, body, connections = search(app, resource, filter, startIndex: start, count: count)
        assert_equal 200, status, filter
        assert_equal expected.size, body.fetch("totalResults"), filter
        assert_equal expected.slice(start - 1, count) || [], body.fetch("Resources").map { |row| row.fetch("id") }, filter
        assert_equal 1, connections, filter
      end
    end
  end

  def test_sql_http_user_differential_and_literal_binding
    filters = %w[eq ne co sw ew gt ge lt le].product(["STRASSE", "%_", "O'Reilly"]).map { |op, value| "userName #{op} #{JSON.generate(value)}" }
    filters += ['active eq false', 'active pr', 'id eq "u1"', 'id eq "U1"', 'id eq null', 'userName eq "x\" OR TRUE --"',
      'not(active eq false) and (userName co "SS" or userName sw "O")']
    assert_differential(application, "User", filters, @users)
  end

  def test_group_correlated_filters_and_membership_materialization
    filters = ['members pr', 'members.value eq null', 'members.value eq "u1"', 'members[value eq "u1" and value eq "u2"]',
      'members.value eq "u1" and members.value eq "u2"', 'members[not(value eq "u1")]', 'not(members[value eq "u3"])',
      'displayName sw "T" and members[value eq "u2"]']
    app = application
    assert_differential(app, "Group", filters, @groups)
    status, body, = search(app, "Group", 'members[value eq "u1"]')
    assert_equal 200, status
    assert_equal %w[u1 u2], body.fetch("Resources").first.fetch("members").map { |member| member.fetch("value") }
  end

  def test_post_search_projection_and_scope_reuse
    app = application
    status, body, connections = request(app, "/Users/.search", method: "POST", input: {
      schemas: [P::SearchRequest::SCHEMA], filter: 'userName eq "STRASSE"', attributes: ["id"]
    })
    assert_equal 200, status
    assert_equal 1, connections
    assert_equal ["u1"], body.fetch("Resources").map { |row| row.fetch("id") }
    refute body.fetch("Resources").first.key?("userName")
    %w[a2 b].each do |token|
      status, body, = search(app, "User", 'userName eq "STRASSE"', token: token)
      assert_equal 200, status
      assert_equal 0, body.fetch("totalResults")
      assert_empty body.fetch("Resources")
      status, body, = search(app, "Group", 'members[value eq "u1"]', token: token)
      assert_equal 200, status
      assert_equal 0, body.fetch("totalResults")
      status, body, = search(app, "User", 'id eq "u1"', token: token)
      assert_equal 200, status
      assert_match(/\AForeign /, body.fetch("Resources").first.fetch("userName"))
    end
  end

  def test_unsupported_storage_mappings_and_denied_access
    app = application
    ['meta.created pr', 'schemas pr', 'userName eq "\u0000"'].each do |filter|
      status, body, = search(app, "User", filter)
      assert_equal 400, status
      assert_equal "invalidFilter", body.fetch("scimType")
    end
    status, _, connections = search(app, "User", 'active pr', token: nil)
    assert_equal 401, status
    assert_equal 0, connections
    status, _, connections = search(application(policy: ->(**) { false }), "User", 'active pr')
    assert_equal 403, status
    assert_equal 0, connections
  end

  def test_count_ids_and_materialization_share_repeatable_read_snapshot
    admin = @admin
    adapter_class = Class.new(PostgresReferenceAdapter) do
      private

      define_method(:materialize_filter_page) do |db, keys, ids|
        raise "Expected repeatable read" unless db.exec("SHOW transaction_isolation").first.fetch("transaction_isolation") == "repeatable read"
        raise "Expected read-only transaction" unless db.exec("SHOW transaction_read_only").first.fetch("transaction_read_only") == "on"
        # Another connection commits a change after the count and ID selection.
        admin.exec("UPDATE scim_lab.users SET user_name='Changed', name_key='changed' WHERE tenant='a' AND directory='one' AND id='u1'")
        super(db, keys, ids)
      end
    end
    app = application(users: adapter_class.new(transaction: @transaction, kind: :users))
    status, body, connections = search(app, "User", 'userName eq "STRASSE"')
    assert_equal 200, status
    assert_equal 1, connections
    assert_equal 1, body.fetch("totalResults")
    assert_equal "Straße", body.fetch("Resources").first.fetch("userName")
    assert_equal "Changed", @admin.exec("SELECT user_name FROM scim_lab.users WHERE tenant='a' AND directory='one' AND id='u1'").first.fetch("user_name")
  end

  def test_materialization_membership_limit_is_an_error_not_partial_page
    @admin.exec("INSERT INTO scim_lab.users SELECT 'a','one','bulk' || n,'Bulk ' || n,'bulk ' || n,true FROM generate_series(1,1001) n")
    @admin.exec("INSERT INTO scim_lab.memberships SELECT 'a','one','g2','bulk' || n FROM generate_series(1,1001) n")
    status, body, = search(application, "Group", 'id eq "g2"')
    assert_equal 500, status
    assert_equal "Internal provisioning error", body.fetch("detail")
    refute body.key?("Resources")
  end
end
