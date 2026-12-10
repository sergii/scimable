# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "active_record/railtie"
require "action_controller/railtie"
require "doorkeeper"
require "scimable/rails"
require "scimable/testing/list_page"
require "minitest/autorun"
require "rack/mock"
require "json"
require "erb"

installed = File.realpath(Gem.loaded_specs.fetch("scimable").full_gem_path)
abort "Expected isolated installed gem" unless installed.start_with?(File.realpath(ENV.fetch("GEM_HOME")) + "/gems/")
abort "Expected Doorkeeper 5.9.10" unless Gem.loaded_specs.fetch("doorkeeper").version.to_s == "5.9.10"
require_relative "../../examples/crmable/identity/doorkeeper_credential_verifier"

class OAuthAcceptanceApp < Rails::Application
  config.root = Dir.pwd
  config.eager_load = false
  config.secret_key_base = "synthetic-doorkeeper-acceptance-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_controller.allow_forgery_protection = false
  config.action_dispatch.show_exceptions = :none
end

Doorkeeper.configure do
  orm :active_record
  grant_flows %w[client_credentials]
  default_scopes :read
  optional_scopes :scim
  hash_token_secrets
  access_token_expires_in 3600
end

# Configure a disposable SQLite DB before boot; no production credentials.
OAuthAcceptanceApp.config.paths["config/database"] = [File.join(Dir.pwd, "database.yml")]
OAuthAcceptanceApp.initialize!
ActiveRecord::Base.establish_connection(adapter: "sqlite3", database: ":memory:")
ActiveRecord::Migration.verbose = false
migration = File.join(Gem.loaded_specs.fetch("doorkeeper").full_gem_path, "lib/generators/doorkeeper/templates/migration.rb.erb")
migration_version = "[8.1]"
eval(ERB.new(File.read(migration)).result(binding), TOPLEVEL_BINDING, migration)
CreateDoorkeeperTables.new.change

BINDINGS = {}
POLICIES = {}
CALLS = []
VERIFIER = Identity::DoorkeeperCredentialVerifier.new(access_tokens: Doorkeeper::AccessToken, resolve_principal: ->(token) {
  BINDINGS[token.application_id]
})
AUTH = Scimable::Authentication.new(verify: VERIFIER)
USERS = Scimable::Rails::UsersEndpoint.new(authentication: AUTH,
  authorize: ->(principal:, **_) { POLICIES.fetch(principal.actor_ref, false) },
  adapter: ->(scope:, operation:, query:, **) {
    CALLS << [scope.tenant_key, scope.directory_key, operation]
    raise Scimable::InvalidRequest unless operation == :list
    Scimable::Testing::ListPage.users(query, [{"id" => "user-#{scope.tenant_key}-#{scope.directory_key}", "userName" => "#{scope.tenant_key}@example.invalid", "active" => true}])
  })
OAuthAcceptanceApp.routes.draw do
  use_doorkeeper
  mount USERS, at: "/scim/v2/Users"
end

class DoorkeeperAcceptanceTest < Minitest::Test
  def setup
    Doorkeeper::AccessToken.delete_all
    Doorkeeper::Application.delete_all
    BINDINGS.clear; POLICIES.clear; CALLS.clear
    @a = application("a", "one")
    @b = application("b", "two")
    @http = Rack::MockRequest.new(OAuthAcceptanceApp)
  end

  def application(tenant, directory)
    app = Doorkeeper::Application.create!(name: "fixture-#{tenant}", redirect_uri: "", scopes: "read scim", confidential: true)
    actor = "integration:#{app.id}"
    BINDINGS[app.id] = Scimable::AuthenticatedPrincipal.new(scope: Scimable::Scope.new(tenant_key: tenant, directory_key: directory), actor_ref: actor)
    POLICIES[actor] = true
    app
  end

  def issue(app, scope: "scim")
    response = @http.post("/oauth/token", "CONTENT_TYPE" => "application/x-www-form-urlencoded", input: URI.encode_www_form(grant_type: "client_credentials", client_id: app.uid, client_secret: app.secret, scope: scope))
    assert_equal 200, response.status, response.body
    JSON.parse(response.body).fetch("access_token")
  end

  def request(token)
    @http.get("/scim/v2/Users", "HTTP_AUTHORIZATION" => "Bearer #{token}", "HTTP_ACCEPT" => "application/scim+json")
  end

  def test_real_grant_hashed_token_and_tenant_isolation
    one = issue(@a); two = issue(@b)
    record = Doorkeeper::AccessToken.by_token(one)
    refute_nil record
    refute_equal one, record.token
    assert_nil record.resource_owner_id
    assert_equal @a.id, record.application_id
    assert_nil Doorkeeper::AccessToken.by_token(record.token)
    [[one, "user-a-one"], [two, "user-b-two"]].each do |token, id|
      response = request(token)
      assert_equal 200, response.status
      assert_equal [id], JSON.parse(response.body).fetch("Resources").map { |r| r.fetch("id") }
    end
    assert_equal [["a", "one", :list], ["b", "two", :list]], CALLS
  end

  def test_revocation_and_reissue
    token = issue(@a)
    assert_equal 200, request(token).status
    Doorkeeper::AccessToken.by_token(token).revoke
    assert_equal 401, request(token).status
    replacement = issue(@a)
    refute_equal token, replacement
    assert_equal 200, request(replacement).status
    assert_equal 401, request(token).status
  end

  def test_expiration_rechecked_without_cache
    token = issue(@a)
    assert_equal 200, request(token).status
    Doorkeeper::AccessToken.by_token(token).update!(created_at: 2.hours.ago)
    assert_equal 401, request(token).status
    assert_equal 1, CALLS.length
  end

  def test_wrong_scope_and_unknown_token
    token = issue(@a, scope: "read")
    assert_equal 401, request(token).status
    assert_equal 401, request("unknown-credential").status
    assert_empty CALLS
  end

  def test_binding_disabled_and_policy_denial_distinct
    token = issue(@a)
    POLICIES[BINDINGS.fetch(@a.id).actor_ref] = false
    assert_equal 403, request(token).status
    BINDINGS.delete(@a.id)
    assert_equal 401, request(token).status
    assert_empty CALLS
  end
end
