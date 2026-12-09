# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"

require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimitar"
require "minitest/autorun"
require "securerandom"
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

# No persistent database, real users, credentials or production configuration.
module UsersFixture
  USER_SCHEMA = "urn:ietf:params:scim:schemas:core:2.0:User"
  CREDENTIALS = {
    "fixture-a" => Scimable::Scope.new(tenant_key: "a", directory_key: "one"),
    "fixture-b" => Scimable::Scope.new(tenant_key: "b", directory_key: "one"),
    "fixture-a-two" => Scimable::Scope.new(tenant_key: "a", directory_key: "two"),
    "fixture-read-only" => Scimable::Scope.new(tenant_key: "readonly", directory_key: "one")
  }.freeze

  class Resource
    def self.scim_resource_type
      Scimitar::Resources::User
    end
  end

  class Store
    def initialize
      @rows = {}
    end

    def call(scope:, operation:, resource_id:, payload:, query:)
      rows = (@rows[[scope.tenant_key, scope.directory_key]] ||= {})
      case operation
      when :list
        rows.values.map(&:dup)
      when :fetch
        rows.fetch(resource_id) do
          raise Scimitar::ErrorResponse.new(status: 404, detail: "Resource not found")
        end.dup
      when :create
        name = payload["userName"]
        unless name.is_a?(String) && !name.strip.empty?
          raise Scimitar::ResourceInvalidError.new("userName required")
        end
        if rows.values.any? { |row| row.fetch("userName").casecmp?(name) }
          raise Scimitar::ErrorResponse.new(status: 409, scimType: "uniqueness", detail: "Duplicate userName")
        end

        id = SecureRandom.uuid
        rows[id] = {
          "schemas" => [USER_SCHEMA],
          "id" => id,
          "userName" => name,
          "active" => payload.fetch("active", true).nil? ? true : payload.fetch("active", true),
          "meta" => { "resourceType" => "User", "location" => "/scim/v2/Users/#{id}" }
        }
        rows[id].dup
      else
        raise Scimable::InvalidRequest, "Operation not implemented in this experiment"
      end
    end
  end

  class << self
    attr_accessor :gateway

    def reset!
      self.gateway = Scimable::Provisioning.new(
        resolve_scope: ->(credential) { CREDENTIALS[credential] },
        authorize: ->(scope:, operation:, **) { scope.tenant_key != "readonly" || operation != :create },
        adapter: Store.new
      )
    end
  end
end

Scimitar.engine_configuration = Scimitar::EngineConfiguration.new(
  token_authenticator: proc do |token, _options|
    @fixture_credential = UsersFixture::CREDENTIALS.key?(token) ? token : nil
    !@fixture_credential.nil?
  end
)

class ExperimentUsersController < Scimitar::ResourcesController
  rescue_from Scimable::Forbidden do
    render json: {
      schemas: ["urn:ietf:params:scim:api:messages:2.0:Error"],
      status: "403", detail: "Provisioning operation denied"
    }, status: :forbidden, content_type: "application/scim+json"
  end

  def index
    if params[:filter].present?
      raise Scimitar::ErrorResponse.new(status: 400, scimType: "invalidFilter", detail: "Filtering not implemented")
    end

    rows = dispatch_provisioning(:list)
    page = scim_pagination_info(rows.length)
    super(page, rows.drop(page.offset).take(page.limit)) { |row| row }
  end

  def show
    super { |id| dispatch_provisioning(:fetch, resource_id: id) }
  end

  def create
    super do |resource|
      row = dispatch_provisioning(:create, payload: resource.as_json.stringify_keys)
      response.set_header("Location", row.fetch("meta").fetch("location"))
      row
    end
  end

  protected

  def storage_class
    UsersFixture::Resource
  end

  private

  def dispatch_provisioning(operation, **arguments)
    UsersFixture.gateway.call(credential: @fixture_credential, operation: operation, **arguments)
  end
end

UsersExperimentApplication.routes.draw do
  get "/scim/v2/Users", to: "experiment_users#index", defaults: { format: :scim }
  get "/scim/v2/Users/:id", to: "experiment_users#show", defaults: { format: :scim }
  post "/scim/v2/Users", to: "experiment_users#create", defaults: { format: :scim }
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
    assert_equal 400, request(:get, "#{PATH}?filter=userName%20eq%20%22first%22").status
  end
end
