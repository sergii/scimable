# frozen_string_literal: true

abort "This experiment requires RAILS_ENV=test" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "active_record/railtie"
require "scimitar"
require "minitest/autorun"
require_relative "../../lib/scimable"
require_relative "group_store"

class GroupsExperimentApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-groups-test-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_dispatch.show_exceptions = :none
  config.action_controller.allow_forgery_protection = false
end
GroupsExperimentApplication.initialize!
require_relative "groups_http_controller"

Scimitar.engine_configuration = Scimitar::EngineConfiguration.new(
  custom_authenticator: proc do
    response.set_header("WWW-Authenticate", "Bearer")
    match = /\ABearer ([^\s,]+)\z/i.match(request.authorization.to_s)
    if match
      begin
        @principal = GroupsHttpFixture::AUTHENTICATION.call(match[1])
        true
      rescue Scimable::Unauthorized
        false
      end
    else
      false
    end
  end
)

GroupsExperimentApplication.routes.draw do
  get "/scim/v2/Groups", to: "experiment_groups#index", defaults: { format: :scim }
  get "/scim/v2/Groups/:id", to: "experiment_groups#show", defaults: { format: :scim }
  post "/scim/v2/Groups", to: "experiment_groups#create", defaults: { format: :scim }
  put "/scim/v2/Groups/:id", to: "experiment_groups#replace", defaults: { format: :scim }
  patch "/scim/v2/Groups/:id", to: "experiment_groups#update", defaults: { format: :scim }
  delete "/scim/v2/Groups/:id", to: "experiment_groups#destroy", defaults: { format: :scim }
end

class GroupsHttpTest < Minitest::Test
  PATH = "/scim/v2/Groups"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

  def setup
    GroupsHttpFixture.reset!
    @session = ActionDispatch::Integration::Session.new(GroupsExperimentApplication)
  end

  def request(method, path = PATH, token: "fixture-a", body: nil, authorization: nil)
    headers = { "ACCEPT" => "application/scim+json" }
    headers["Authorization"] = authorization || "Bearer #{token}" if authorization || token
    if body
      headers["CONTENT_TYPE"] = "application/scim+json"
      @session.public_send(method, path, params: JSON.generate(body), headers: headers)
    else
      @session.public_send(method, path, headers: headers)
    end
    @session.response
  end

  def document(name = "Engineering", members: ["shared"])
    { "schemas" => [GROUP], "displayName" => name, "members" => members.map { |id| { "value" => id } } }
  end

  def create(token: "fixture-a", name: "Engineering", members: ["shared"])
    response = request(:post, token: token, body: document(name, members: members))
    assert_equal 201, response.status, response.body
    assert_equal "application/scim+json", response.media_type
    JSON.parse(response.body)
  end

  def path(group) = "#{PATH}/#{group.fetch("id")}"
  def parsed(response) = JSON.parse(response.body)
  def patch(*ops) = { "schemas" => [PATCH], "Operations" => ops }
  def op(verb, path, value = nil)
    { "op" => verb, "path" => path }.tap { |h| h["value"] = value unless value.nil? }
  end
  def error(response, status, type = nil)
    assert_equal status, response.status, response.body
    assert_equal "application/scim+json", response.media_type
    body = parsed(response)
    assert_equal ["urn:ietf:params:scim:api:messages:2.0:Error"], body.fetch("schemas")
    assert_equal status.to_s, body.fetch("status")
    assert_equal type, body.fetch("scimType") if type
  end

  def test_create_get_and_server_metadata
    group = create
    assert_equal [GROUP], group.fetch("schemas")
    assert_equal "Engineering", group.fetch("displayName")
    assert_equal [{ "value" => "shared" }], group.fetch("members")
    assert_equal "Group", group.fetch("meta").fetch("resourceType")
    assert_equal path(group), @session.response.headers.fetch("Location")
    assert_equal group, parsed(request(:get, path(group)))
  end

  def test_scoped_list_and_fetch
    groups = %w[fixture-a fixture-b fixture-a-two].to_h { |token| [token, create(token: token)] }
    groups.each do |token, own|
      list = parsed(request(:get, token: token))
      assert_equal [own], list.fetch("Resources")
      assert_equal 1, list.fetch("totalResults")
      (groups.values - [own]).each { |other| error(request(:get, path(other), token: token), 404) }
    end
  end

  def test_replace_preserves_id_and_clears_members
    group = create
    updated = parsed(request(:put, path(group), body: document("Changed", members: [])))
    assert_equal group.fetch("id"), updated.fetch("id")
    assert_equal "Changed", updated.fetch("displayName")
    assert_empty updated.fetch("members")
    assert_equal updated, parsed(request(:get, path(group)))
  end

  def test_ordered_patch_and_filtered_removal
    group = create
    body = patch(op("add", "members", [{ "value" => "local" }]),
      op("remove", 'members[value eq "shared"]'), op("Replace", "displayName", "Renamed"))
    response = request(:patch, path(group), body: body)
    assert_equal 200, response.status, response.body
    updated = parsed(response)
    assert_equal [{ "value" => "local" }], updated.fetch("members")
    assert_equal "Renamed", updated.fetch("displayName")
    assert_equal updated, parsed(request(:get, path(group)))
    assert_equal updated, parsed(request(:patch, path(group), body: body))
    assert_empty parsed(request(:patch, path(group), body: patch(op("remove", "members")))).fetch("members")
  end

  def test_replace_members_and_pathless_patch
    group = create
    body = patch({ "op" => "replace", "value" => { "displayName" => "Changed", "members" => [{ "value" => "local" }] } })
    updated = parsed(request(:patch, path(group), body: body))
    assert_equal "Changed", updated.fetch("displayName")
    assert_equal [{ "value" => "local" }], updated.fetch("members")
  end

  def test_invalid_batch_is_atomic
    group = create
    error(request(:patch, path(group), body: patch(op("replace", "displayName", "Changed"),
      op("add", "members", [{ "value" => "foreign" }]))), 400, "invalidValue")
    assert_equal group, parsed(request(:get, path(group)))
    error(request(:patch, path(group), body: patch(op("replace", "displayName", "Changed"), op("replace", "id", "forged"))), 400, "invalidPath")
    assert_equal group, parsed(request(:get, path(group)))
  end

  def test_foreign_member_reference_rejected_on_create_and_replace
    group = create
    %w[foreign remote missing].each do |member|
      error(request(:post, body: document(members: [member])), 400, "invalidValue")
      error(request(:put, path(group), body: document(members: [member])), 400, "invalidValue")
    end
    assert_equal [group], parsed(request(:get)).fetch("Resources")
  end

  def test_cross_scope_mutations_are_not_found
    group = create
    %w[fixture-b fixture-a-two].each do |token|
      error(request(:put, path(group), token: token, body: document("Other")), 404)
      error(request(:patch, path(group), token: token, body: patch(op("replace", "displayName", "Other"))), 404)
      error(request(:delete, path(group), token: token), 404)
    end
    assert_equal group, parsed(request(:get, path(group)))
  end

  def test_authentication_and_authorization
    group = create
    [nil, "unknown"].each do |token|
      error(request(:get, token: token), 401)
      assert_match(/Bearer/i, @session.response.headers.fetch("WWW-Authenticate"))
      error(request(:post, token: token, body: document), 401)
    end
    error(request(:get, authorization: "Token fixture-a"), 401)
    assert_equal group, parsed(request(:get, path(group), token: "fixture-read-only"))
    error(request(:post, token: "fixture-read-only", body: document), 403)
    error(request(:put, path(group), token: "fixture-read-only", body: document), 403)
    error(request(:patch, path(group), token: "fixture-read-only", body: patch(op("remove", "members"))), 403)
    error(request(:delete, path(group), token: "fixture-read-only"), 403)
    assert_equal group, parsed(request(:get, path(group)))
  end

  def test_delete_group_does_not_delete_users
    group = create
    response = request(:delete, path(group))
    assert_equal 204, response.status, response.body
    assert_empty response.body
    error(request(:get, path(group)), 404)
    error(request(:delete, path(group)), 404)
    assert_equal [{ "value" => "shared" }], create.fetch("members")
  end

  def test_pagination_and_unsupported_filter
    create(name: "First")
    second = create(name: "Second")
    list = parsed(request(:get, "#{PATH}?startIndex=2&count=1"))
    assert_equal [second], list.fetch("Resources")
    assert_equal 2, list.fetch("totalResults")
    assert_equal 1, list.fetch("itemsPerPage")
    assert_equal 2, list.fetch("startIndex")
    assert_empty parsed(request(:get, "#{PATH}?count=0")).fetch("Resources")
    error(request(:get, "#{PATH}?filter=displayName%20co%20%22First%22"), 400, "invalidFilter")
    error(request(:get, "#{PATH}?count=abc"), 400, "invalidValue")
  end

  def test_rejects_nested_groups_and_forged_identifiers
    group = create
    error(request(:post, body: document.merge("id" => "forged")), 400, "invalidValue")
    error(request(:put, path(group), body: document.merge("tenant_key" => "b")), 400, "invalidValue")
    error(request(:post, body: document.merge("members" => [{ "value" => "shared", "type" => "Group" }])), 400, "invalidValue")
    error(request(:patch, path(group), body: patch(op("remove", 'members[value co "shared"]'))), 400, "invalidPath")
    assert_equal group, parsed(request(:get, path(group)))
  end

  def raw_request(method, path, raw)
    @session.public_send(method, path, params: raw, headers: {
      "ACCEPT" => "application/scim+json", "CONTENT_TYPE" => "application/scim+json",
      "Authorization" => "Bearer fixture-a"
    })
    @session.response
  end

  def test_malformed_and_duplicate_json_are_rejected_without_reflecting_payload
    group = create
    malformed = '{"private_marker":'
    response = raw_request(:patch, path(group), malformed)
    error(response, 400, "invalidSyntax")
    refute_includes response.body, "private_marker"
    duplicate = '{"schemas":["' + GROUP + '"],"displayName":"First","displayName":"Second"}'
    error(raw_request(:put, path(group), duplicate), 400, "invalidSyntax")
    assert_equal group, parsed(request(:get, path(group)))
  end

  def test_query_id_cannot_override_route_identity
    first = create(name: "First")
    second = create(name: "Second")
    response = request(:put, "#{path(first)}?id=#{second.fetch("id")}", body: document("Changed"))
    assert_equal 200, response.status, response.body
    assert_equal first.fetch("id"), parsed(response).fetch("id")
    assert_equal second, parsed(request(:get, path(second)))
    assert_equal "Changed", parsed(request(:get, path(first))).fetch("displayName")
  end

  def test_wire_limits_and_invalid_member_shapes
    group = create
    error(request(:patch, path(group), body: patch(*Array.new(101) { op("replace", "displayName", "Other") })), 400, "invalidSyntax")
    error(request(:post, body: document(members: Array.new(1001, "shared"))), 400, "invalidValue")
    error(request(:post, body: document.merge("displayName" => "a" * (128 * 1024))), 400, "invalidSyntax")
    error(request(:patch, path(group), body: patch(op("add", "members", [{ "value" => 123 }]))), 400, "invalidValue")
    assert_equal group, parsed(request(:get, path(group)))
  end

end
