# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimitar"
require "minitest/autorun"
require "securerandom"
require "uri"
require_relative "../../lib/scimable"

class UsersExperimentApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-users-http-test-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_dispatch.show_exceptions = :none
  config.action_controller.allow_forgery_protection = false
end

UsersExperimentApplication.initialize!

require_relative "users_http_fixture"

Scimitar.engine_configuration = Scimitar::EngineConfiguration.new(
  token_authenticator: proc do |token, _options|
    @fixture_credential = UsersFixture::CREDENTIALS.key?(token) ? token : nil
    !@fixture_credential.nil?
  end
)

require_relative "discovery_controller"

UsersExperimentApplication.routes.draw do
  get "/scim/v2/ServiceProviderConfig", to: "experiment_discovery#configuration", defaults: { format: :scim }
  get "/scim/v2/ResourceTypes", to: "experiment_discovery#resource_types", defaults: { format: :scim }
  get "/scim/v2/ResourceTypes/:id", to: "experiment_discovery#resource_type", defaults: { format: :scim }
  get "/scim/v2/Schemas", to: "experiment_discovery#schemas", defaults: { format: :scim }
  get "/scim/v2/Schemas/:id", to: "experiment_discovery#schema", constraints: { id: /[^\/]+/ }, format: false, defaults: { format: :scim }
  get "/scim/v2/Users", to: "experiment_users#index", defaults: { format: :scim }
  get "/scim/v2/Users/:id", to: "experiment_users#show", defaults: { format: :scim }
  post "/scim/v2/Users", to: "experiment_users#create", defaults: { format: :scim }
  put "/scim/v2/Users/:id", to: "experiment_users#replace", defaults: { format: :scim }
  patch "/scim/v2/Users/:id", to: "experiment_users#update", defaults: { format: :scim }
  delete "/scim/v2/Users/:id", to: "experiment_users#destroy", defaults: { format: :scim }
end

class UsersHttpTest < Minitest::Test
  PATH = "/scim/v2/Users"

  def setup
    UsersFixture.reset!
    @session = ActionDispatch::Integration::Session.new(UsersExperimentApplication)
  end

  def request(method, path = PATH, token: "fixture-a", body: nil)
    headers = { "ACCEPT" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    if body
      headers["CONTENT_TYPE"] = "application/scim+json"
      @session.public_send(method, path, params: JSON.generate(body), headers: headers)
    else
      @session.public_send(method, path, headers: headers)
    end
    @session.response
  end

  def create(name = "person@example.invalid", token: "fixture-a", extra: {})
    response = request(:post, token: token, body: {
      "schemas" => [UsersFixture::USER_SCHEMA], "userName" => name, "active" => true
    }.merge(extra))
    assert_equal 201, response.status, response.body
    assert_match(%r{application/scim\+json}, response.media_type)
    JSON.parse(response.body)
  end

  def test_authentication_is_required
    [nil, "unknown"].each do |token|
      response = request(:get, token: token)
      assert_equal 401, response.status, response.body
      assert_match(/Bearer/i, response.headers.fetch("WWW-Authenticate"))
      assert_equal 401, request(:post, token: token, body: {
        "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "denied@example.invalid"
      }).status
    end
    assert_equal 0, JSON.parse(request(:get).body).fetch("totalResults")
  end

  def test_create_and_retrieve_resource
    row = create
    assert_equal "person@example.invalid", row.fetch("userName")
    assert_equal true, row.fetch("active")
    assert_equal "#{PATH}/#{row.fetch("id")}", @session.response.headers.fetch("Location")
    response = request(:get, "#{PATH}/#{row.fetch("id")}")
    assert_equal 200, response.status, response.body
    assert_equal row.fetch("id"), JSON.parse(response.body).fetch("id")
  end

  def test_list_and_fetch_are_scoped_to_directory
    first = create
    second = create(token: "fixture-b")
    third = create(token: "fixture-a-two")
    assert_equal 3, [first, second, third].map { |row| row.fetch("id") }.uniq.size
    { "fixture-a" => first, "fixture-b" => second, "fixture-a-two" => third }.each do |token, own|
      response = request(:get, token: token)
      assert_equal 200, response.status, response.body
      list = JSON.parse(response.body)
      assert_equal 1, list.fetch("totalResults")
      assert_equal [own.fetch("id")], list.fetch("Resources").map { |row| row.fetch("id") }
      ([first, second, third] - [own]).each do |other|
        assert_equal 404, request(:get, "#{PATH}/#{other.fetch("id")}", token: token).status
      end
    end
  end

  def test_authorization_is_separate_from_authentication
    response = request(:post, token: "fixture-read-only", body: {
      "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "blocked@example.invalid"
    })
    assert_equal 403, response.status, response.body
    assert_equal 0, JSON.parse(request(:get, token: "fixture-read-only").body).fetch("totalResults")
  end

  def test_duplicate_names_are_rejected_within_scope_only
    create
    response = request(:post, body: {
      "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "PERSON@example.invalid"
    })
    assert_equal 409, response.status, response.body
    assert_equal "uniqueness", JSON.parse(response.body).fetch("scimType")
    create(token: "fixture-b")
  end

  def test_pagination_and_unsupported_filter
    create("first@example.invalid")
    create("second@example.invalid")
    response = request(:get, "#{PATH}?startIndex=2&count=1")
    assert_equal 200, response.status, response.body
    list = JSON.parse(response.body)
    assert_equal 2, list.fetch("totalResults")
    assert_equal 1, list.fetch("Resources").length
    assert_equal "second@example.invalid", list.fetch("Resources").first.fetch("userName")
    assert_equal 400, request(:get, "#{PATH}?filter=userName%20co%20%22first%22").status
  end
  def user_path(row)
    "#{PATH}/#{row.fetch("id")}"
  end

  def replacement(name, active: true)
    { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => name, "active" => active }
  end

  def patch_document(*operations)
    { "schemas" => [UsersFixture::PATCH_SCHEMA], "Operations" => operations }
  end

  def test_filter_is_case_insensitive_and_scoped
    own = create("first@example.invalid")
    create("second@example.invalid")
    create("first@example.invalid", token: "fixture-b")
    filter = URI.encode_www_form(filter: 'userName eq "FIRST@example.invalid"')
    response = request(:get, "#{PATH}?#{filter}")
    assert_equal 200, response.status, response.body
    list = JSON.parse(response.body)
    assert_equal 1, list.fetch("totalResults")
    assert_equal [own.fetch("id")], list.fetch("Resources").map { |row| row.fetch("id") }
    filter = URI.encode_www_form(filter: 'userName eq "missing@example.invalid"')
    assert_equal 0, JSON.parse(request(:get, "#{PATH}?#{filter}").body).fetch("totalResults")
  end

  def test_replace_preserves_server_identifier
    row = create
    response = request(:put, user_path(row), body: replacement("renamed@example.invalid", active: false))
    assert_equal 200, response.status, response.body
    updated = JSON.parse(response.body)
    assert_equal row.fetch("id"), updated.fetch("id")
    assert_equal "renamed@example.invalid", updated.fetch("userName")
    assert_equal false, updated.fetch("active")
    assert_equal updated, JSON.parse(request(:get, user_path(row)).body)
  end

  def test_patch_deactivate_and_reactivate
    row = create
    response = request(:patch, user_path(row), body: patch_document(
      { "op" => "replace", "path" => "active", "value" => false }
    ))
    assert_equal 200, response.status, response.body
    assert_equal false, JSON.parse(response.body).fetch("active")
    assert_equal false, JSON.parse(request(:get, user_path(row)).body).fetch("active")

    response = request(:patch, user_path(row), body: patch_document(
      { "op" => "Replace", "value" => { "active" => true, "userName" => "returned@example.invalid" } }
    ))
    assert_equal 200, response.status, response.body
    updated = JSON.parse(response.body)
    assert_equal true, updated.fetch("active")
    assert_equal "returned@example.invalid", updated.fetch("userName")
    assert_equal row.fetch("id"), updated.fetch("id")
  end

  def test_invalid_patch_is_atomic
    row = create
    response = request(:patch, user_path(row), body: patch_document(
      { "op" => "replace", "path" => "active", "value" => false },
      { "op" => "replace", "path" => "id", "value" => "forged" }
    ))
    assert_equal 400, response.status, response.body
    assert_equal row, JSON.parse(request(:get, user_path(row)).body)
  end

  def test_duplicate_update_does_not_change_original
    first = create("first@example.invalid")
    create("second@example.invalid")
    response = request(:put, user_path(first), body: replacement("SECOND@example.invalid"))
    assert_equal 409, response.status, response.body
    assert_equal first, JSON.parse(request(:get, user_path(first)).body)
    response = request(:patch, user_path(first), body: patch_document(
      { "op" => "replace", "path" => "userName", "value" => "SECOND@example.invalid" }
    ))
    assert_equal 409, response.status, response.body
    assert_equal first, JSON.parse(request(:get, user_path(first)).body)
  end

  def test_mutations_cannot_cross_scopes
    row = create
    %w[fixture-b fixture-a-two].each do |token|
      assert_equal 404, request(:put, user_path(row), token: token, body: replacement("other@example.invalid")).status
      assert_equal 404, request(:patch, user_path(row), token: token, body: patch_document(
        { "op" => "replace", "path" => "active", "value" => false }
      )).status
      assert_equal 404, request(:delete, user_path(row), token: token).status
    end
    assert_equal row, JSON.parse(request(:get, user_path(row)).body)
  end

  def test_mutations_require_authentication_and_authorization
    row = create
    { nil => 401, "unknown" => 401, "fixture-read-only" => 403 }.each do |token, status|
      assert_equal status, request(:put, user_path(row), token: token, body: replacement("other@example.invalid")).status
      assert_equal status, request(:patch, user_path(row), token: token, body: patch_document(
        { "op" => "replace", "path" => "active", "value" => false }
      )).status
      assert_equal status, request(:delete, user_path(row), token: token).status
    end
    assert_equal row, JSON.parse(request(:get, user_path(row)).body)
  end

  def test_delete_hides_only_target_resource
    row = create
    other = create(token: "fixture-b")
    response = request(:delete, user_path(row))
    assert_equal 204, response.status, response.body
    assert_empty response.body
    assert_equal 404, request(:get, user_path(row)).status
    assert_equal 404, request(:delete, user_path(row)).status
    assert_equal 0, JSON.parse(request(:get).body).fetch("totalResults")
    assert_equal other, JSON.parse(request(:get, user_path(other), token: "fixture-b").body)
  end
  def test_discovery_requires_valid_credentials
    discovery_paths.each do |path|
      [nil, "unknown"].each do |token|
        response = request(:get, path, token: token)
        assert_equal 401, response.status, response.body
        assert_match(/Bearer/i, response.headers.fetch("WWW-Authenticate"))
        assert_equal "401", JSON.parse(response.body).fetch("status")
      end
    end
  end

  def test_discovery_advertises_only_verified_general_capabilities
    response = request(:get, "/scim/v2/ServiceProviderConfig")
    assert_equal 200, response.status, response.body
    assert_equal "application/scim+json", response.media_type
    document = JSON.parse(response.body)
    assert_equal ["urn:ietf:params:scim:schemas:core:2.0:ServiceProviderConfig"], document.fetch("schemas")
    %w[patch bulk filter changePassword sort etag].each do |capability|
      assert_equal false, document.fetch(capability).fetch("supported"), capability
    end
    assert_equal ["oauthbearertoken"], document.fetch("authenticationSchemes").map { |item| item.fetch("type") }
    assert_equal "ServiceProviderConfig", document.fetch("meta").fetch("resourceType")
  end

  def test_schema_route_preserves_full_urn
    urn = UsersFixture::USER_SCHEMA
    parameters = UsersExperimentApplication.routes.recognize_path("/scim/v2/Schemas/#{urn}", method: :get)
    assert_equal urn, parameters.fetch(:id)
    assert_equal "experiment_discovery", parameters.fetch(:controller)
    assert_equal "schema", parameters.fetch(:action)
  end

  def test_resource_types_and_schemas_are_consistent
    response = request(:get, "/scim/v2/ResourceTypes")
    assert_equal 200, response.status, response.body
    list = JSON.parse(response.body)
    assert_equal ["urn:ietf:params:scim:api:messages:2.0:ListResponse"], list.fetch("schemas")
    assert_equal 1, list.fetch("totalResults")
    assert_equal 1, list.fetch("itemsPerPage")
    assert_equal 1, list.fetch("startIndex")
    type = list.fetch("Resources").sole
    assert_equal "User", type.fetch("id")
    assert_equal "/Users", type.fetch("endpoint")
    assert_equal UsersFixture::USER_SCHEMA, type.fetch("schema")
    assert_equal [], type.fetch("schemaExtensions")
    assert_equal type, JSON.parse(request(:get, "/scim/v2/ResourceTypes/User").body)

    response = request(:get, "/scim/v2/Schemas")
    assert_equal 200, response.status, response.body
    list = JSON.parse(response.body)
    assert_equal 1, list.fetch("totalResults")
    schema = list.fetch("Resources").sole
    assert_equal type.fetch("schema"), schema.fetch("id")
    assert_equal %w[active userName], schema.fetch("attributes").map { |item| item.fetch("name") }.sort
    assert_equal schema, JSON.parse(request(:get, "/scim/v2/Schemas/#{schema.fetch("id")}").body)
    username = schema.fetch("attributes").find { |item| item.fetch("name") == "userName" }
    assert_equal true, username.fetch("required")
    assert_equal false, username.fetch("caseExact")
  end

  def test_discovery_does_not_expose_tenant_data
    create("private-fixture@example.invalid")
    discovery_paths.each do |path|
      response = request(:get, path)
      assert_equal 200, response.status, response.body
      body = JSON.parse(response.body)
      other = request(:get, path, token: "fixture-read-only")
      assert_equal 200, other.status
      assert_equal body, JSON.parse(other.body)
      refute_includes other.body, "private-fixture@example.invalid"
      refute_includes other.body, "fixture-read-only"
    end
  end

  def test_unknown_discovery_resources_and_filters
    ["/scim/v2/ResourceTypes/Group", "/scim/v2/Schemas/unknown"].each do |path|
      response = request(:get, path)
      assert_equal 404, response.status, response.body
      assert_equal "404", JSON.parse(response.body).fetch("status")
    end
    discovery_paths.each do |path|
      response = request(:get, "#{path}?filter=userName%20eq%20%22test%22")
      assert_equal 403, response.status, response.body
      assert_equal "403", JSON.parse(response.body).fetch("status")
    end
  end

  private

  def discovery_paths
    [
      "/scim/v2/ServiceProviderConfig",
      "/scim/v2/ResourceTypes",
      "/scim/v2/ResourceTypes/User",
      "/scim/v2/Schemas",
      "/scim/v2/Schemas/#{UsersFixture::USER_SCHEMA}"
    ]
  end
end
