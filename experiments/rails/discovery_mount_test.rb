# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "minitest/autorun"
require "rack/mock"
require "scimable/rails"

module DiscoveryMountHost
  AUTH = Scimable::Authentication.new(verify: ->(token) {
    raise IOError, "private verifier error" if token == "outage"
    if %w[a b denied].include?(token)
      Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: token, directory_key: "one"), actor_ref: token)
    end
  })
  POLICY = ->(principal:) { principal.actor_ref != "denied" }
  ADAPTER = ->(**) { raise "Discovery must not access the resource adapter" }
  USERS = Scimable::Rails::UsersEndpoint.new(authentication: AUTH, authorize: ->(**) { true }, adapter: ADAPTER,
    external_ids: true, profile_attributes: true)
  GROUPS = Scimable::Rails::GroupsEndpoint.new(authentication: AUTH, authorize: ->(**) { true }, adapter: ADAPTER)
  DISCOVERY = Scimable::Rails::DiscoveryEndpoint.new(authentication: AUTH, authorize: POLICY, users: USERS, groups: GROUPS)
end

class DiscoveryMountApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-discovery-mount-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
end
DiscoveryMountApplication.initialize!
DiscoveryMountApplication.routes.draw do
  mount DiscoveryMountHost::USERS, at: "/identity/scim/Users"
  mount DiscoveryMountHost::GROUPS, at: "/identity/scim/Groups"
  mount DiscoveryMountHost::DISCOVERY, at: "/identity/scim"
  get "/health", to: ->(_) { [200, { "content-type" => "text/plain" }, ["ok"]] }
end

class DiscoveryMountTest < Minitest::Test
  ROOT = "/identity/scim"
  USER = Scimable::Protocol::UserWire::USER
  GROUP = Scimable::Protocol::GroupWire::GROUP
  PATHS = ["/ServiceProviderConfig", "/ResourceTypes", "/ResourceTypes/User", "/ResourceTypes/Group", "/Schemas", "/Schemas/#{USER}", "/Schemas/#{GROUP}"].freeze

  def setup
    @session = ActionDispatch::Integration::Session.new(DiscoveryMountApplication)
  end

  def request(path, token: "a", method: :get)
    headers = { "Accept" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    @session.public_send(method, ROOT + path, headers: headers)
    @session.response
  end

  def document(path, **options)
    response = request(path, **options)
    assert_equal 200, response.status, response.body
    assert_equal "application/scim+json", response.media_type
    assert_includes response.headers.fetch("Cache-Control"), "no-store"
    JSON.parse(response.body)
  end

  def test_resource_types_and_schema_details_match
    types = document("/ResourceTypes")
    schemas = document("/Schemas")
    [types, schemas].each do |list|
      assert_equal 2, list.fetch("totalResults")
      assert_equal 2, list.fetch("itemsPerPage")
      assert_equal 1, list.fetch("startIndex")
      assert_equal [Scimable::Protocol::GroupWire::LIST], list.fetch("schemas")
    end
    assert_equal [USER, GROUP], schemas.fetch("Resources").map { |row| row.fetch("id") }
    types.fetch("Resources").each do |row|
      assert_equal "/#{row.fetch('id')}s", row.fetch("endpoint")
      assert_equal [], row.fetch("schemaExtensions")
      assert_equal row, document("/ResourceTypes/#{row.fetch('id')}")
      assert_equal "#{ROOT}/ResourceTypes/#{row.fetch('id')}", row.fetch("meta").fetch("location")
    end
    schemas.fetch("Resources").each do |row|
      assert_equal row, document("/Schemas/#{row.fetch('id')}")
      assert_equal "#{ROOT}/Schemas/#{row.fetch('id')}", row.fetch("meta").fetch("location")
    end
  end

  def test_profile_configuration_is_reflected_without_enterprise_extension
    user = document("/Schemas/#{USER}")
    assert_equal Scimable::Protocol::UserWire.fields(external_ids: false, profile_attributes: true).sort,
      user.fetch("attributes").map { |row| row.fetch("name") }.sort
    assert_includes user.fetch("description"), "externalId attribute enabled"
    group = document("/Schemas/#{GROUP}")
    assert_equal %w[displayName members], group.fetch("attributes").map { |row| row.fetch("name") }
    assert_includes group.fetch("description"), "externalId attribute disabled"
    assert_equal 404, request("/Schemas/urn:ietf:params:scim:schemas:extension:enterprise:2.0:User").status
  end

  def test_configuration_is_conservative_and_relative_to_mount
    config = document("/ServiceProviderConfig")
    %w[patch filter bulk changePassword sort etag].each { |name| assert_equal false, config.fetch(name).fetch("supported") }
    assert_equal ["oauthbearertoken"], config.fetch("authenticationSchemes").map { |item| item.fetch("type") }
    assert_equal "#{ROOT}/ServiceProviderConfig", config.fetch("meta").fetch("location")
    mock = Rack::MockRequest.new(DiscoveryMountHost::DISCOVERY)
    result = mock.get("/ServiceProviderConfig", "HTTP_AUTHORIZATION" => "Bearer a", "HTTP_HOST" => "forged.invalid", "SCRIPT_NAME" => "/alternate")
    assert_equal 200, result.status
    refute_includes result.body, "forged.invalid"
    assert_equal "/alternate/ServiceProviderConfig", JSON.parse(result.body).fetch("meta").fetch("location")
  end

  def test_authentication_and_explicit_policy_apply_to_all_paths
    PATHS.each do |path|
      [nil, "unknown"].each do |token|
        response = request(path, token: token)
        assert_equal 401, response.status
        assert_match(/Bearer/, response.headers.fetch("WWW-Authenticate"))
      end
      assert_equal 403, request(path, token: "denied").status
      assert_equal document(path), document(path, token: "b")
    end
    response = request("/Schemas", token: "outage")
    assert_equal 500, response.status
    refute_includes response.body, "private"
  end

  def test_unknown_paths_queries_and_methods_are_rejected
    ["/ResourceTypes/Unknown", "/Schemas/unknown", "/nope"].each { |path| assert_equal 404, request(path).status }
    ["?filter=x", "?count=2", "?count=1&count=2"].each { |query| assert_equal 400, request("/Schemas#{query}").status }
    env = Rack::MockRequest.env_for("/Schemas", "HTTP_AUTHORIZATION" => "Bearer a")
    env["QUERY_STRING"] = "x=%ZZ"
    assert_equal 400, DiscoveryMountHost::DISCOVERY.call(env).first
    response = request("/Schemas", method: :post)
    assert_equal 405, response.status
    assert_equal "GET", response.headers.fetch("Allow")
    @session.get("/health")
    assert_equal "ok", @session.response.body
  end

  def test_resource_catalog_depends_on_actual_endpoint_options
    args = { authentication: DiscoveryMountHost::AUTH, authorize: DiscoveryMountHost::POLICY }
    users = Scimable::Rails::UsersEndpoint.new(authentication: DiscoveryMountHost::AUTH, authorize: ->(**) { true }, adapter: DiscoveryMountHost::ADAPTER)
    endpoint = Scimable::Rails::DiscoveryEndpoint.new(**args, users: users)
    mock = Rack::MockRequest.new(endpoint)
    headers = { "HTTP_AUTHORIZATION" => "Bearer a" }
    response = mock.get("/Schemas", headers)
    assert_equal 200, response.status
    schema = JSON.parse(response.body).fetch("Resources").sole
    assert_equal %w[userName active], schema.fetch("attributes").map { |row| row.fetch("name") }
    assert_includes schema.fetch("description"), "externalId attribute disabled"
    assert_equal 404, mock.get("/ResourceTypes/Group", headers).status
    group_only = Rack::MockRequest.new(Scimable::Rails::DiscoveryEndpoint.new(**args, groups: DiscoveryMountHost::GROUPS))
    assert_equal ["Group"], JSON.parse(group_only.get("/ResourceTypes", headers).body).fetch("Resources").map { |row| row.fetch("id") }
    assert_equal 404, group_only.get("/Schemas/#{USER}", headers).status
    assert_raises(ArgumentError) { Scimable::Rails::DiscoveryEndpoint.new(**args) }
    assert_raises(ArgumentError) { Scimable::Rails::DiscoveryEndpoint.new(**args, users: DiscoveryMountHost::GROUPS) }
  end

  def test_policy_must_return_explicit_true
    endpoint = Scimable::Rails::DiscoveryEndpoint.new(authentication: DiscoveryMountHost::AUTH,
      authorize: ->(**) { "true" }, users: DiscoveryMountHost::USERS)
    assert_equal 403, Rack::MockRequest.new(endpoint).get("/Schemas", "HTTP_AUTHORIZATION" => "Bearer a").status
  end
end
