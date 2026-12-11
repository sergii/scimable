# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require_relative "adapter"
require_relative "transaction_test"
require_relative "filter_query_test"
require_relative "patch_query_test"
require_relative "generic_filter_http_test"
require_relative "generic_patch_http_test"
require_relative "generic_user_patch_http_test"

class PostgreSQLAcceptanceTest < Minitest::Test
  USER = Scimable::Protocol::UserWire::USER
  GROUP = Scimable::Protocol::GroupWire::GROUP
  PATCH = Scimable::Protocol::GroupWire::PATCH

  def setup
    @admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
    abort "Disposable database required" unless @admin.db == "scim_lab"
    @admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
    @connect = -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) }
    @scopes = { "a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
      "a2" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
      "b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one") }
    auth = Scimable::Authentication.new(verify: ->(token) {
      scope = @scopes[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token) if scope
    })
    @transaction = PostgresReferenceTransaction.new(connection_factory: @connect)
    @users_adapter = PostgresReferenceAdapter.new(transaction: @transaction, kind: :users)
    @groups_adapter = PostgresReferenceAdapter.new(transaction: @transaction, kind: :groups)
    @auth = auth
    @policy = ->(principal:, scope:, **) { principal.scope.equal?(scope) }
    @users = Scimable::Rack::UsersEndpoint.new(authentication: auth, authorize: @policy, adapter: @users_adapter, unit_of_work: @transaction)
    @groups = Scimable::Rack::GroupsEndpoint.new(authentication: auth, authorize: @policy, adapter: @groups_adapter, unit_of_work: @transaction)
  end

  def teardown
    @admin&.close
  end

  def request(app, method, path = "/", token: "a", body: nil)
    response = ::Rack::MockRequest.new(app).request(method, path, "SCRIPT_NAME" => app.equal?(@users) ? "/scim/Users" : "/scim/Groups",
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json", input: body && JSON.generate(body))
    [response.status, response.body.empty? ? nil : JSON.parse(response.body)]
  end

  def create_user(name, token = "a")
    status, row = request(@users, "POST", token: token, body: { schemas: [USER], userName: name })
    assert_equal 201, status, row.inspect
    row.fetch("id")
  end

  def create_group(ids)
    status, row = request(@groups, "POST", body: { schemas: [GROUP], displayName: "Team", members: ids.map { |id| { value: id } } })
    assert_equal 201, status, row.inspect
    row.fetch("id")
  end

  def test_scope_isolation_and_database_role
    @scopes.each_value do |scope|
      @admin.exec_params("INSERT INTO scim_lab.users VALUES ($1,$2,'same',$3,$4,true)", [scope.tenant_key, scope.directory_key, scope.directory_key + scope.tenant_key, scope.directory_key + scope.tenant_key])
    end
    @scopes.each do |token, scope|
      status, row = request(@users, "GET", "/same", token: token)
      assert_equal 200, status
      assert_equal scope.directory_key + scope.tenant_key, row.fetch("userName")
    end
    @connect.call.tap do |db|
      begin
        assert_equal "f", db.exec("SELECT rolsuper OR rolbypassrls AS privileged FROM pg_roles WHERE rolname=current_user")[0]["privileged"]
        assert_equal 0, db.exec("SELECT * FROM scim_lab.users").ntuples
        db.exec("BEGIN")
        db.exec("SELECT set_config('scim_lab.tenant','a',true), set_config('scim_lab.directory','one',true)")
        assert_equal 1, db.exec("SELECT * FROM scim_lab.users").ntuples
        assert_raises(PG::InsufficientPrivilege) { db.exec("INSERT INTO scim_lab.users VALUES ('b','one','cross','x','x',true)") }
        db.exec("ROLLBACK")
        assert_equal 0, db.exec("SELECT * FROM scim_lab.users").ntuples
      ensure
        db.close
      end
    end
  end

  def test_filter_page_count_and_unicode
    alice = create_user("Straße")
    create_user("Bob")
    create_user("Straße", "b")
    status, row = request(@users, "GET", '/?filter=userName%20eq%20%22STRASSE%22')
    assert_equal 200, status
    assert_equal 1, row.fetch("totalResults")
    assert_equal [alice], row.fetch("Resources").map { |r| r.fetch("id") }
    status, row = request(@users, "GET", "/?count=0")
    assert_equal 200, status
    assert_equal 2, row.fetch("totalResults")
    assert_empty row.fetch("Resources")
    status, row = request(@users, "GET", "/?startIndex=2&count=1")
    assert_equal 200, status
    assert_equal 2, row.fetch("totalResults")
    assert_equal 1, row.fetch("Resources").size
  end

  def test_atomic_patch_and_cross_scope_membership
    user = create_user("Alice")
    foreign = create_user("Foreign", "b")
    group = create_group([user])
    status, = request(@groups, "PATCH", "/#{group}", body: { schemas: [PATCH], Operations: [
      { op: "replace", path: "displayName", value: "Changed" }, { op: "add", path: "members", value: [{ value: foreign }] }] })
    assert_equal 400, status
    status, row = request(@groups, "GET", "/#{group}")
    assert_equal 200, status
    assert_equal "Team", row.fetch("displayName")
    assert_equal [user], row.fetch("members").map { |m| m.fetch("value") }
    # A direct insert bypassing the application resolver still fails at the FK.
    db = @connect.call
    db.exec("BEGIN")
    db.exec("SELECT set_config('scim_lab.tenant','a',true), set_config('scim_lab.directory','one',true)")
    assert_raises(PG::ForeignKeyViolation) { db.exec_params("INSERT INTO scim_lab.memberships VALUES ('a','one',$1,$2)", [group, foreign]) }
    db.exec("ROLLBACK")
    db.close
    assert_equal 204, request(@users, "DELETE", "/#{user}").first
    assert_empty request(@groups, "GET", "/#{group}").last.fetch("members")
  end

  def test_database_failure_rolls_back_written_group_label_and_members
    user = create_user("Alice")
    second = create_user("Second")
    group = create_group([user])
    @admin.exec(<<~SQL)
      CREATE FUNCTION scim_lab.reject_second_member() RETURNS trigger LANGUAGE plpgsql AS $$
      BEGIN RAISE EXCEPTION 'Injected SQL failure'; END $$;
      CREATE TRIGGER reject_second_member BEFORE INSERT ON scim_lab.memberships
      FOR EACH ROW WHEN (NEW.user_id = #{@admin.escape_literal(second)}) EXECUTE FUNCTION scim_lab.reject_second_member();
    SQL
    status, = request(@groups, "PATCH", "/#{group}", body: { schemas: [PATCH], Operations: [
      { op: "replace", path: "displayName", value: "Changed" }, { op: "add", path: "members", value: [{ value: second }] }] })
    assert_equal 500, status
    status, row = request(@groups, "GET", "/#{group}")
    assert_equal 200, status
    assert_equal "Team", row.fetch("displayName")
    assert_equal [user], row.fetch("members").map { |member| member.fetch("value") }
  ensure
    @admin.exec("DROP TRIGGER IF EXISTS reject_second_member ON scim_lab.memberships; DROP FUNCTION IF EXISTS scim_lab.reject_second_member()")
  end

  def test_invalid_http_snapshot_rolls_back_database_mutation
    invalid = ->(**args) { @users_adapter.call(**args); { id: "invalid" } }
    @users = Scimable::Rack::UsersEndpoint.new(authentication: @auth, authorize: @policy, adapter: invalid, unit_of_work: @transaction)
    status, row = request(@users, "POST", body: { schemas: [USER], userName: "Rollback" })
    assert_equal 500, status
    assert_equal "Internal provisioning error", row.fetch("detail")
    assert_equal "0", @admin.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count")
  end

  def test_http_serialization_failure_rolls_back_database_mutation
    endpoint_type = Class.new(Scimable::Rack::UsersEndpoint) do
      private

      def json(status, document, headers = {})
        JSON.generate(Float::NAN) if status == 201
        super
      end
    end
    @users = endpoint_type.new(authentication: @auth, authorize: @policy, adapter: @users_adapter, unit_of_work: @transaction)
    status, = request(@users, "POST", body: { schemas: [USER], userName: "Rollback" })
    assert_equal 500, status
    assert_equal "0", @admin.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count")
  end

  def test_retry_after_discarded_http_response_prevents_duplicate
    create_user("Retry")
    status, row = request(@users, "POST", body: { schemas: [USER], userName: "RETRY" })
    assert_equal 409, status
    assert_equal "uniqueness", row.fetch("scimType")
    assert_equal "1", @admin.exec("SELECT count(*) FROM scim_lab.users").first.fetch("count")
  end

  def race(*jobs)
    ready, go = Queue.new, Queue.new
    threads = jobs.map { |job| Thread.new { ready << true; go.pop; job.call } }
    jobs.size.times { ready.pop }
    jobs.size.times { go << true }
    threads.map(&:value)
  end

  def test_concurrent_duplicate_creation_and_group_updates
    results = race(*%w[Concurrent CONCURRENT].map { |name| -> { request(@users, "POST", body: { schemas: [USER], userName: name }).first } })
    assert_equal [201, 409], results.sort
    first, second = create_user("First"), create_user("Second")
    group = create_group([])
    results = race(*[first, second].map { |id| -> { request(@groups, "PATCH", "/#{group}", body: { schemas: [PATCH], Operations: [{ op: "add", path: "members", value: [{ value: id }] }] }).first } })
    assert_equal [200, 200], results.sort
    assert_equal [first, second].sort, request(@groups, "GET", "/#{group}").last.fetch("members").map { |m| m.fetch("value") }.sort
  end
end
