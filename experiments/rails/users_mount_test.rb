# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "minitest/autorun"
require "rack/mock"
require "securerandom"
require "monitor"
require "scimable/rails"
require "scimable/testing/list_page"
require "scimable/testing/wire_user_adapter"

# Synthetic host only. Production adapters own scoped storage and transactions.
module MountedUsersHost
  Wire = Scimable::Protocol::UserWire
  class << self
    attr_reader :calls, :policies, :verifications

    def reset!
      @rows = {}
      @calls = []
      @policies = []
      @verifications = []
      @lock = Monitor.new
    end

    def verify(token)
      @verifications << token
      raise IOError, "private verifier failure" if token == "outage"
      return unless %w[a b a-two readonly].include?(token)
      scope = Scimable::Scope.new(tenant_key: token == "b" ? "b" : "a", directory_key: token == "a-two" ? "two" : "one")
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token)
    end

    def authorize(principal:, **args)
      @policies << [principal, args]
      principal.actor_ref != "readonly" || %i[list fetch].include?(args[:operation])
    end

    def dispatch(scope:, operation:, resource_id:, payload:, query:, allow_unassigned_active: false)
      @calls << [scope, operation, resource_id, payload, query]
      raise IOError, "private storage failure" if resource_id == "outage"
      return { "id" => "wrong-id", "userName" => "hidden", "active" => true } if resource_id == "wrong"
      return { "id" => "invalid", "userName" => "hidden", "active" => "true" } if resource_id == "invalid"
      @lock.synchronize do
        rows = (@rows[[scope.tenant_key, scope.directory_key]] ||= {})
        case operation
        when :list then Scimable::Testing::ListPage.users(query, rows.values).then { |page| Scimable::ListResult.new(rows: page.rows.map(&:deep_dup), total_results: page.total_results) }
        when :fetch then rows.fetch(resource_id) { raise Scimable::NotFound }.deep_dup
        when :remove then rows.delete(resource_id) { raise Scimable::NotFound }; true
        when :create, :replace, :patch
          id = operation == :create ? SecureRandom.uuid : resource_id
          previous = rows.fetch(id) { raise Scimable::NotFound } unless operation == :create
          row = case operation
          when :patch then Wire.apply_patch(previous, payload, allow_unassigned_active: allow_unassigned_active)
          when :replace then Wire.apply_replacement(previous, payload, allow_unassigned_active: allow_unassigned_active)
          else payload.merge("id" => id)
          end
          raise Scimable::Conflict if rows.any? { |other, item| other != id && item.fetch("userName").casecmp?(row.fetch("userName")) }
          rows[id] = row.deep_dup
          row.merge("internal_secret" => "never serialize").deep_dup
        end
      end
    end
  end
end

class MountedUsersApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-users-mount-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
end
MountedUsersApplication.initialize!
MountedUsersApplication.routes.draw do
  mount Scimable::Rails::UsersEndpoint.new(authentication: Scimable::Authentication.new(verify: MountedUsersHost.method(:verify)),
    authorize: MountedUsersHost.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(MountedUsersHost.method(:dispatch)), external_ids: true, profile_attributes: true), at: "/identity/scim/Users"
  get "/health", to: ->(_) { [200, { "content-type" => "text/plain" }, ["ok"]] }
end

class UsersMountTest < Minitest::Test
  PATH = "/identity/scim/Users"
  WIRE = Scimable::Protocol::UserWire
  def setup
    MountedUsersHost.reset!
    @session = ActionDispatch::Integration::Session.new(MountedUsersApplication)
  end

  def request(method, path = PATH, token: "a", body: nil, raw: nil, type: "application/scim+json")
    headers = { "Accept" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    headers["Content-Type"] = type if body || raw
    @session.public_send(method, path, params: raw || (JSON.generate(body) if body), headers: headers)
    @session.response
  end

  def doc(name = "user@example.invalid", **extra)
    { schemas: [WIRE::USER], userName: name }.merge(extra)
  end

  def create(name = "user@example.invalid", token: "a", **extra)
    response = request(:post, token: token, body: doc(name, **extra))
    assert_equal 201, response.status, response.body
    JSON.parse(response.body)
  end

  def patch(*ops)
    { schemas: [WIRE::PATCH], Operations: ops }
  end

  def path(row)
    "#{PATH}/#{row.fetch('id')}"
  end

  def test_rejects_unpaired_unicode_surrogate_without_dispatch
    row = create
    path = "#{PATH}/#{row.fetch('id')}"
    before = MountedUsersHost.calls.size
    raw = %Q({"schemas":["#{WIRE::PATCH}"],"Operations":[{"op":"replace","path":"\\uDC00","value":"x"}]})
    response = request(:patch, path, raw: raw)
    assert_equal 400, response.status, response.body
    assert_equal "invalidSyntax", JSON.parse(response.body).fetch("scimType")
    assert_equal before, MountedUsersHost.calls.size
    assert_equal row, JSON.parse(request(:get, path).body)
  end

  def test_mount_crud_and_safe_projection
    row = create(externalId: "EXT", displayName: "Example", name: { givenName: "Ada" })
    assert_equal true, row.fetch("active")
    assert_equal path(row), @session.response.headers.fetch("Location")
    assert_equal path(row), row.dig("meta", "location")
    refute row.key?("internal_secret")
    assert_equal row, JSON.parse(request(:get, path(row)).body)
    response = request(:put, path(row), body: doc("renamed@example.invalid", id: row.fetch("id"), active: false))
    assert_equal 200, response.status
    updated = JSON.parse(response.body)
    assert_equal row.fetch("id"), updated.fetch("id")
    assert_equal false, updated.fetch("active")
    refute updated.key?("externalId")
    refute updated.key?("name")
    assert_equal 204, request(:delete, path(row)).status
    assert_equal 404, request(:get, path(row)).status
    assert_equal 200, request(:get, "/health", token: nil).status
  end

  def test_authentication_authorization_and_principal
    [nil, "unknown", "bad token"].each do |token|
      assert_equal 401, request(:post, token: token, raw: "broken").status
      assert_match(/Bearer/, @session.response.headers.fetch("WWW-Authenticate"))
    end
    assert_empty MountedUsersHost.calls
    assert_equal 403, request(:post, token: "readonly", body: doc).status
    assert_empty MountedUsersHost.calls
    assert_equal "readonly", MountedUsersHost.policies.last.first.actor_ref
    assert_equal 200, request(:get, token: "readonly").status
    principal, args = MountedUsersHost.policies.last
    assert_same principal.scope, args.fetch(:scope)
  end

  def test_tenant_and_directory_isolation
    row = create(externalId: "EXT")
    %w[b a-two].each do |token|
      assert_equal 404, request(:get, path(row), token: token).status
      assert_equal 404, request(:put, path(row), token: token, body: doc).status
      assert_equal 404, request(:patch, path(row), token: token, body: patch({ op: "replace", path: "active", value: false })).status
      assert_equal 404, request(:delete, path(row), token: token).status
      assert_equal 0, JSON.parse(request(:get, token: token).body).fetch("totalResults")
      create(token: token, externalId: "EXT")
    end
    assert_equal row, JSON.parse(request(:get, path(row)).body)
  end

  def test_filter_and_pagination
    row = create("Ada@example.invalid", externalId: "EXT")
    create("other@example.invalid", externalId: "ext")
    create("Ada@example.invalid", token: "b", externalId: "EXT")
    %w[userName externalId].zip(['"ADA@example.invalid"', '"EXT"']).each do |key, value|
      query = URI.encode_www_form(filter: "#{key} eq #{value}")
      response = request(:get, "#{PATH}?#{query}")
      assert_equal 200, response.status
      assert_equal [row.fetch("id")], JSON.parse(response.body).fetch("Resources").map { |item| item.fetch("id") }
    end
    page = JSON.parse(request(:get, "#{PATH}?startIndex=2&count=100").body)
    assert_equal 2, page.fetch("totalResults")
    assert_equal 1, page.fetch("itemsPerPage")
    assert_equal 0, JSON.parse(request(:get, "#{PATH}?count=0").body).fetch("itemsPerPage")
  end

  def test_patch_profile_and_lifecycle
    row = create(name: { givenName: "Ada", familyName: "Example" }, emails: [{ value: "old@example.invalid", primary: true }])
    response = request(:patch, path(row), body: patch({ op: "Replace", value: { id: row.fetch("id"), active: false, externalId: "NEW" } },
      { op: "replace", path: "name.givenName", value: "Grace" }, { op: "add", path: "emails", value: [{ value: "new@example.invalid", primary: true }] }))
    assert_equal 200, response.status, response.body
    updated = JSON.parse(response.body)
    assert_equal false, updated.fetch("active")
    assert_equal "Grace", updated.dig("name", "givenName")
    assert_equal "Example", updated.dig("name", "familyName")
    assert_equal [false, true], updated.fetch("emails").map { |item| item.fetch("primary") }
    assert_equal "NEW", updated.fetch("externalId")
    assert_equal 200, request(:patch, path(row), body: patch({ op: "remove", path: "externalId" }, { op: "replace", path: "active", value: true })).status
    refute JSON.parse(@session.response.body).key?("externalId")
  end

  def test_atomic_invalid_and_duplicate_mutations
    row = create
    create("other@example.invalid")
    assert_equal 409, request(:post, body: doc("USER@example.invalid")).status
    response = request(:patch, path(row), body: patch({ op: "replace", path: "active", value: false }, { op: "replace", path: "userName", value: "OTHER@example.invalid" }))
    assert_equal 409, response.status
    assert_equal "uniqueness", JSON.parse(response.body).fetch("scimType")
    count = MountedUsersHost.calls.size
    assert_equal 400, request(:patch, path(row), body: patch({ op: "replace", path: "active", value: false }, { op: "replace", path: "id", value: "forged" })).status
    assert_equal count, MountedUsersHost.calls.size
    assert_equal row, JSON.parse(request(:get, path(row)).body)
  end

  def test_invalid_requests_do_not_dispatch
    row = create
    count = MountedUsersHost.calls.size
    assert_equal 400, request(:put, path(row), body: doc(id: "forged")).status
    assert_equal 400, request(:post, raw: '{"schemas":[],"schemas":[]}').status
    assert_equal 400, request(:post, body: doc(active: nil)).status
    assert_equal 400, request(:post, body: doc(tenant_key: "b")).status
    assert_equal 400, request(:post, body: doc, type: "text/plain").status
    assert_equal 400, request(:get, "#{PATH}?count=1&count=2").status
    assert_equal 400, request(:delete, "#{path(row)}?id=other").status
    assert_equal 400, request(:post, raw: "x" * (Scimable::Protocol::GroupWire::MAX_BODY + 1)).status
    assert_equal count, MountedUsersHost.calls.size
  end

  def test_errors_are_sanitized_and_scim
    [request(:get, token: "outage"), request(:get, "#{PATH}/outage"), request(:get, "#{PATH}/wrong"), request(:get, "#{PATH}/invalid")].each do |response|
      assert_equal 500, response.status, response.body
      assert_equal "application/scim+json", response.media_type
      assert_includes response.headers.fetch("Cache-Control"), "no-store"
      refute_includes response.body, "private"
      refute_includes response.body, "hidden"
    end
  end

  def test_options_are_explicit_and_no_scimitar_loading
    endpoint = Scimable::Rails::UsersEndpoint.new(authentication: Scimable::Authentication.new(verify: MountedUsersHost.method(:verify)),
      authorize: MountedUsersHost.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(MountedUsersHost.method(:dispatch)))
    create(externalId: "EXT", title: "Engineer")
    mock = Rack::MockRequest.new(endpoint)
    headers = { "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH }
    row = JSON.parse(mock.get("/", headers).body).fetch("Resources").first
    refute row.key?("externalId")
    refute row.key?("title")
    assert_equal 400, mock.get("/?filter=externalId%20eq%20%22EXT%22", headers).status
    assert_equal 400, mock.post("/", headers.merge("CONTENT_TYPE" => "application/scim+json", input: JSON.generate(doc(title: "Hidden")))).status
    refute defined?(Scimitar)
  end
  def test_put_omission_cannot_reactivate_a_disabled_user
    row = create(active: false, displayName: "Old")
    response = request(:put, path(row), body: doc("new@example.invalid"))
    assert_equal 200, response.status, response.body
    refute JSON.parse(response.body).fetch("active")
    refute JSON.parse(response.body).key?("displayName")
    refute MountedUsersHost.calls.last.fetch(3).key?("active")
    refute JSON.parse(request(:get, path(row)).body).fetch("active")
    assert_equal 400, request(:patch, path(row), body: patch({ op: "remove", path: "active" })).status
    refute JSON.parse(request(:get, path(row)).body).fetch("active")
    assert_equal 200, request(:put, path(row), body: doc("new@example.invalid", active: true)).status
    assert JSON.parse(request(:get, path(row)).body).fetch("active")
  end

  def test_optional_active_requires_explicit_host_opt_in_and_preserves_absence
    endpoint = Scimable::Rails::UsersEndpoint.new(authentication: Scimable::Authentication.new(verify: MountedUsersHost.method(:verify)),
      authorize: MountedUsersHost.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(->(**args) { MountedUsersHost.dispatch(**args, allow_unassigned_active: true) }),
      allow_unassigned_active: true)
    mock = Rack::MockRequest.new(endpoint)
    headers = { "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => PATH, "CONTENT_TYPE" => "application/scim+json" }
    response = mock.post("/", headers.merge(input: JSON.generate(doc(active: false))))
    assert_equal 201, response.status, response.body
    id = JSON.parse(response.body).fetch("id")
    url = "/#{id}"
    response = mock.patch(url, headers.merge(input: JSON.generate(patch({ op: "remove", path: "active" }))))
    assert_equal 200, response.status, response.body
    refute JSON.parse(response.body).key?("active")
    refute JSON.parse(mock.get(url, headers).body).key?("active")
    response = mock.put(url, headers.merge(input: JSON.generate(doc)))
    assert_equal 200, response.status, response.body
    refute JSON.parse(response.body).key?("active")
    response = mock.patch(url, headers.merge(input: JSON.generate(patch({ op: "replace", path: "active", value: true }))))
    assert_equal 200, response.status, response.body
    assert JSON.parse(response.body).fetch("active")
    response = mock.put(url, headers.merge(input: JSON.generate(doc(active: nil))))
    assert_equal 200, response.status, response.body
    refute JSON.parse(response.body).key?("active")
    response = mock.post("/", headers.merge(input: JSON.generate(doc("unassigned@example.invalid"))))
    assert_equal 201, response.status, response.body
    refute JSON.parse(response.body).key?("active")
  end

end
