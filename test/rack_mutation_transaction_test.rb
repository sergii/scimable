# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "rack/lint"
require "scimable/rack"

class RackMutationTransactionTest < Minitest::Test
  User = Scimable::Protocol::UserWire
  Group = Scimable::Protocol::GroupWire

  def setup
    @scope = Scimable::Scope.new(tenant_key: "tenant", directory_key: "directory")
    @authentication = Scimable::Authentication.new(verify: ->(token) {
      Scimable::AuthenticatedPrincipal.new(scope: @scope, actor_ref: "connector") if token == "allowed"
    })
    @rows = { user: { id: "one", user_name: "Ada", active: true },
      group: { id: "one", display_name: "Engineering", member_ids: [] } }
    @events = []
    @contexts = []
    @invalid_snapshot = false
    @commit_failure = false
    @allow = true
    @unit = ->(**context, &work) do
      @contexts << context
      original = Marshal.load(Marshal.dump(@rows))
      @events << :begin
      begin
        result = work.call
        @events << :prepared
        raise IOError, "private commit failure" if @commit_failure
        @events << :commit
        result
      rescue StandardError
        @rows = original
        @events << :rollback
        raise
      end
    end
  end

  def adapter(type)
    ->(scope:, operation:, resource_id:, payload:, query:) do
      assert_same @scope, scope
      @events << :adapter
      case operation
      when :fetch then @rows.fetch(type)
      when :create, :replace, :patch
        @rows[type] = if operation == :patch && type == :user
          Scimable::UserData.apply_patch(@rows.fetch(type), payload)
        elsif operation == :patch
          Scimable::GroupChanges.new(resolve_member: ->(**) { true }).patch(scope: scope, original: @rows.fetch(type), payload: payload)
        else
          payload.merge(id: resource_id || "new")
        end
        @invalid_snapshot ? { id: "wrong" } : @rows.fetch(type)
      when :remove then @rows.delete(type)
      else flunk "Unexpected operation"
      end
    end
  end

  def resource_config(type, unit)
    { authorize: ->(**) { @events << :authorize; @allow }, adapter: adapter(type), unit_of_work: unit }
  end

  def application(unit: @unit)
    Scimable::Rack::Application.new(authentication: @authentication, authorize_discovery: ->(**) { true },
      users: resource_config(:user, unit), groups: resource_config(:group, unit))
  end

  def request(app, method, path, body: nil, token: "allowed", mount: "/scim/v2")
    options = { "SCRIPT_NAME" => mount, "HTTP_AUTHORIZATION" => "Bearer #{token}" }
    if body
      options["CONTENT_TYPE"] = "application/scim+json"
      options[:input] = JSON.generate(body)
    end
    ::Rack::MockRequest.new(::Rack::Lint.new(app)).request(method, path, options)
  end

  def user_payload
    { schemas: [User::USER], userName: "New user", active: false }
  end

  def group_payload
    { schemas: [Group::GROUP], displayName: "New group", members: [] }
  end

  def test_mutations_use_bound_context_and_return_after_commit
    app = application
    [[:user, "/Users", user_payload], [:group, "/Groups", group_payload]].each do |type, path, body|
      @events.clear
      response = request(app, "POST", path, body: body)
      assert_equal 201, response.status
      assert_equal "/scim/v2#{path}/new", response["location"]
      assert_equal "new", JSON.parse(response.body).fetch("id")
      assert_equal %i[begin authorize adapter prepared commit], @events
      assert_equal({ scope: @scope, resource_type: type, operation: :create, resource_id: nil }, @contexts.last)
      @events.clear
      response = request(app, "DELETE", "#{path}/new")
      assert_equal 204, response.status
      assert_equal %i[begin authorize adapter prepared commit], @events
      assert_equal :remove, @contexts.last.fetch(:operation)
      assert_equal "new", @contexts.last.fetch(:resource_id)
    end
  end

  def test_put_and_patch_use_same_transaction_boundary
    app = application
    assert_equal 200, request(app, "PUT", "/Users/one", body: user_payload).status
    assert_equal :replace, @contexts.last.fetch(:operation)
    patch = { schemas: [User::PATCH], Operations: [{ op: "replace", path: "active", value: true }] }
    @events.clear
    assert_equal 200, request(app, "PATCH", "/Users/one", body: patch).status
    assert_equal true, @rows.fetch(:user).fetch(:active)
    assert_equal %i[begin authorize adapter prepared commit], @events
    assert_equal :patch, @contexts.last.fetch(:operation)
    assert_equal 200, request(app, "PUT", "/Groups/one", body: group_payload).status
    assert_equal :replace, @contexts.last.fetch(:operation)
    patch = { schemas: [Group::PATCH], Operations: [{ op: "replace", path: "displayName", value: "Changed" }] }
    @events.clear
    assert_equal 200, request(app, "PATCH", "/Groups/one", body: patch).status
    assert_equal "Changed", @rows.fetch(:group).fetch(:display_name)
    assert_equal %i[begin authorize adapter prepared commit], @events
  end

  def test_invalid_snapshot_rolls_back_both_resources
    app = application
    original = Marshal.load(Marshal.dump(@rows))
    @invalid_snapshot = true
    [["/Users", user_payload], ["/Groups", group_payload]].each do |path, body|
      @events.clear
      response = request(app, "POST", path, body: body)
      assert_equal 500, response.status
      assert_equal "Internal provisioning error", JSON.parse(response.body).fetch("detail")
      assert_equal original, @rows
      assert_equal %i[begin authorize adapter rollback], @events
      assert_nil response["location"]
    end
  end

  def test_commit_failure_after_response_preparation_returns_sanitized_error
    original = Marshal.load(Marshal.dump(@rows))
    @commit_failure = true
    response = request(application, "POST", "/Users", body: user_payload)
    assert_equal 500, response.status
    assert_equal original, @rows
    assert_equal %i[begin authorize adapter prepared rollback], @events
    refute_includes response.body, "private commit failure"
    assert_nil response["location"]
  end

  def test_json_serialization_failure_rolls_back_before_commit
    endpoint_type = Class.new(Scimable::Rack::UsersEndpoint) do
      private

      def json(status, document, headers = {})
        JSON.generate(Float::NAN) if status == 201
        super
      end
    end
    endpoint = endpoint_type.new(authentication: @authentication, **resource_config(:user, @unit))
    original = Marshal.load(Marshal.dump(@rows))
    response = request(endpoint, "POST", "/", body: user_payload, mount: "/scim/v2/Users")
    assert_equal 500, response.status
    assert_equal original, @rows
    assert_equal %i[begin authorize adapter rollback], @events
  end

  def test_reads_and_invalid_wire_requests_do_not_open_mutation_transaction
    app = application
    assert_equal 200, request(app, "GET", "/Users/one").status
    assert_equal 200, request(app, "GET", "/ServiceProviderConfig").status
    @events.clear
    assert_equal 400, request(app, "POST", "/Users", body: {}).status
    assert_equal 401, request(app, "POST", "/Users", body: user_payload, token: "invalid").status
    assert_empty @contexts
    assert_empty @events
  end

  def test_authorization_denial_rolls_back_without_adapter_call
    @allow = false
    assert_equal 403, request(application, "POST", "/Users", body: user_payload).status
    assert_equal %i[begin authorize rollback], @events
  end

  def test_legacy_adapter_remains_supported
    response = request(application(unit: nil), "POST", "/Users", body: user_payload)
    assert_equal 201, response.status
    assert_equal %i[authorize adapter], @events
    assert_empty @contexts
  end
end
