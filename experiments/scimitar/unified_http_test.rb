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
require_relative "group_store"

class UnifiedExperimentApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-unified-test-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
  config.action_dispatch.show_exceptions = :none
  config.action_controller.allow_forgery_protection = false
end
UnifiedExperimentApplication.initialize!
require_relative "unified_http_fixture"
require_relative "unified_discovery_controller"

UnifiedExperimentApplication.routes.draw do
  get "/scim/v2/ServiceProviderConfig", to: "unified_discovery#configuration", defaults: { format: :scim }
  get "/scim/v2/ResourceTypes", to: "unified_discovery#resource_types", defaults: { format: :scim }
  get "/scim/v2/ResourceTypes/:id", to: "unified_discovery#resource_type", defaults: { format: :scim }
  get "/scim/v2/Schemas", to: "unified_discovery#schemas", defaults: { format: :scim }
  get "/scim/v2/Schemas/:id", to: "unified_discovery#schema", constraints: { id: /[^\/]+/ }, format: false, defaults: { format: :scim }
  { "Users" => "unified_users", "Groups" => "unified_groups" }.each do |resource, controller|
    path = "/scim/v2/#{resource}"
    get path, to: "#{controller}#index", defaults: { format: :scim }
    get "#{path}/:id", to: "#{controller}#show", defaults: { format: :scim }
    post path, to: "#{controller}#create", defaults: { format: :scim }
    put "#{path}/:id", to: "#{controller}#replace", defaults: { format: :scim }
    patch "#{path}/:id", to: "#{controller}#update", defaults: { format: :scim }
    delete "#{path}/:id", to: "#{controller}#destroy", defaults: { format: :scim }
  end
end

class UnifiedHttpTest < Minitest::Test
  USERS = "/scim/v2/Users"
  GROUPS = "/scim/v2/Groups"

  def setup
    UnifiedHttpFixture.reset!
    @session = ActionDispatch::Integration::Session.new(UnifiedExperimentApplication)
  end

  def request(method, path, token: "fixture-a", body: nil, status: 200)
    headers = { "ACCEPT" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    if body
      headers["CONTENT_TYPE"] = "application/scim+json"
      @session.public_send(method, path, params: JSON.generate(body), headers: headers)
    else
      @session.public_send(method, path, headers: headers)
    end
    response = @session.response
    assert_equal status, response.status, response.body
    return assert_empty(response.body) if status == 204

    assert_equal "application/scim+json", response.media_type
    JSON.parse(response.body)
  end

  def user(name = "person@example.invalid", token: "fixture-a")
    request(:post, USERS, token: token, status: 201, body: {
      "schemas" => [UsersFixture::USER_SCHEMA], "userName" => name, "active" => true
    })
  end

  def group_document(members, name: "Engineering")
    { "schemas" => [GroupsHttpWire::GROUP], "displayName" => name, "members" => members.map { |u| { "value" => u.fetch("id") } } }
  end

  def group(*members, token: "fixture-a", name: "Engineering")
    request(:post, GROUPS, token: token, status: 201, body: group_document(members, name: name))
  end

  def user_path(user) = "#{USERS}/#{user.fetch("id")}"
  def group_path(group) = "#{GROUPS}/#{group.fetch("id")}"
  def members(group) = group.fetch("members").map { |member| member.fetch("value") }
  def patch(*operations) = { "schemas" => [UsersFixture::PATCH_SCHEMA], "Operations" => operations }

  # Microsoft Entra outbound provisioning examples, synthetic identifiers only.
  def test_entra_group_lookup_filters_before_pagination_and_excludes_members
    person = user
    group(person, name: "Unrelated")
    team = group(person, name: "Engineering")
    group(name: "ENGINEERING", token: "fixture-b")
    query = URI.encode_www_form(filter: 'displayName eq "engineering"', excludedAttributes: "members", count: 1)
    list = request(:get, "#{GROUPS}?#{query}")
    assert_equal 1, list.fetch("totalResults")
    assert_equal [team.fetch("id")], list.fetch("Resources").map { |row| row.fetch("id") }
    refute list.fetch("Resources").first.key?("members")
    assert_equal 1, list.fetch("itemsPerPage")
    assert_equal 1, list.fetch("startIndex")
    missing = URI.encode_www_form(filter: 'displayName eq "missing"', excludedAttributes: "members")
    empty = request(:get, "#{GROUPS}?#{missing}")
    assert_equal 0, empty.fetch("totalResults")
    assert_empty empty.fetch("Resources")
    projected = request(:get, "#{group_path(team)}?excludedAttributes=members")
    refute projected.key?("members")
    assert_equal team.fetch("id"), projected.fetch("id")
    assert_equal [person.fetch("id")], members(request(:get, group_path(team)))
  end

  def test_entra_membership_patch_with_null_ref_and_legacy_remove_is_idempotent
    first = user("first@example.invalid")
    second = user("second@example.invalid")
    team = group
    refs = [first, second].map { |row| { "$ref" => nil, "value" => row.fetch("id") } }
    add = patch({ "op" => "Add", "path" => "members", "value" => refs })
    2.times do
      assert_equal refs.map { |r| r.fetch("value") }, members(request(:patch, group_path(team), body: add))
    end
    remove = patch({ "op" => "Remove", "path" => "members", "value" => [refs.first] })
    2.times do
      assert_equal [second.fetch("id")], members(request(:patch, group_path(team), body: remove))
    end
    assert_equal second, request(:get, user_path(second))
  end

  def test_entra_compatibility_does_not_expand_reference_or_query_authority
    own = user
    foreign = user(token: "fixture-a-two")
    team = group(own)
    bad = [
      { "$ref" => "https://example.invalid/Users/foreign", "value" => own.fetch("id") },
      { "$ref" => nil, "value" => foreign.fetch("id") },
      { "$ref" => nil, "value" => own.fetch("id"), "type" => "Group" }
    ]
    bad.each do |reference|
      request(:patch, group_path(team), status: 400, body: patch(
        { "op" => "Replace", "path" => "displayName", "value" => "Must roll back" },
        { "op" => "Add", "path" => "members", "value" => [reference] }))
      assert_equal team, request(:get, group_path(team))
    end
    [ 'displayName co "Engineering"', 'displayName eq "Engineering" or displayName eq "Other"' ].each do |filter|
      request(:get, "#{GROUPS}?#{URI.encode_www_form(filter: filter)}", status: 400)
    end
    request(:get, "#{GROUPS}?excludedAttributes=id", status: 400)
    request(:get, "#{group_path(team)}?excludedAttributes=id", status: 400)
    request(:get, "#{group_path(team)}?excludedAttributes=members", token: "fixture-b", status: 404)
  end

  def test_created_user_can_join_group_without_synthetic_seed
    person = user
    team = group(person)
    assert_equal [person.fetch("id")], members(team)
    assert_equal person, request(:get, user_path(person))
    assert_equal team, request(:get, group_path(team))
  end

  def test_cross_tenant_and_directory_references_are_rejected_on_create_replace_patch
    own = user
    team = group(own)
    %w[fixture-b fixture-a-two].each do |token|
      foreign = user(token: token)
      assert_equal "invalidValue", request(:post, GROUPS, body: group_document([foreign]), status: 400).fetch("scimType")
      request(:put, group_path(team), body: group_document([foreign]), status: 400)
      request(:patch, group_path(team), body: patch({ "op" => "add", "path" => "members", "value" => [{ "value" => foreign.fetch("id") }] }), status: 400)
      request(:delete, user_path(own), token: token, status: 404)
    end
    assert_equal team, request(:get, group_path(team))
    assert_equal own, request(:get, user_path(own))
  end

  def test_deactivation_and_reactivation_preserve_directory_membership
    person = user
    team = group(person)
    [false, true].each do |active|
      updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => "active", "value" => active }))
      assert_equal active, updated.fetch("active")
      assert_equal team, request(:get, group_path(team))
    end
  end

  def test_delete_removes_all_memberships_without_affecting_other_users_or_scopes
    person = user
    peer = user("peer@example.invalid")
    first = group(person, peer)
    second = group(person, name: "Other")
    other_person = user(token: "fixture-b")
    other_team = group(other_person, token: "fixture-b")
    directory_person = user(token: "fixture-a-two")
    directory_team = group(directory_person, token: "fixture-a-two")
    request(:delete, user_path(person), status: 204)
    request(:get, user_path(person), status: 404)
    assert_equal [peer.fetch("id")], members(request(:get, group_path(first)))
    assert_empty members(request(:get, group_path(second)))
    assert_equal peer, request(:get, user_path(peer))
    assert_equal other_team, request(:get, group_path(other_team), token: "fixture-b")
    assert_equal directory_team, request(:get, group_path(directory_team), token: "fixture-a-two")
    request(:post, GROUPS, body: group_document([person]), status: 400)
    request(:patch, group_path(first), body: patch({ "op" => "add", "path" => "members", "value" => [{ "value" => person.fetch("id") }] }), status: 400)
    request(:delete, user_path(person), status: 404)
  end

  def test_group_deletion_does_not_delete_user
    person = user
    team = group(person)
    request(:delete, group_path(team), status: 204)
    request(:get, group_path(team), status: 404)
    assert_equal person, request(:get, user_path(person))
    assert_equal [person.fetch("id")], members(group(person))
  end

  def test_cleanup_failure_rolls_back_user_and_all_group_mutations
    person = user
    first = group(person)
    second = group(person, name: "Other")
    storage = UnifiedHttpFixture.host.groups_storage
    count = 0
    storage.after_replace = -> { count += 1; raise IOError, "internal_private_marker" if count == 2 }
    error = request(:delete, user_path(person), status: 500)
    assert_equal 2, count
    refute_includes JSON.generate(error), "internal_private_marker"
    assert_equal person, request(:get, user_path(person))
    assert_equal first, request(:get, group_path(first))
    assert_equal second, request(:get, group_path(second))
    storage.after_replace = nil
    request(:delete, user_path(person), status: 204)
    assert_empty members(request(:get, group_path(first)))
    assert_empty members(request(:get, group_path(second)))
  end

  def test_shared_authentication_and_denial_before_mutation
    person = user
    team = group(person)
    [nil, "unknown", "fixture-read-only"].each do |token|
      status = token == "fixture-read-only" ? 403 : 401
      request(:delete, user_path(person), token: token, status: status)
      request(:delete, group_path(team), token: token, status: status)
    end
    assert_equal person, request(:get, user_path(person))
    assert_equal team, request(:get, group_path(team))
  end

  def test_recreated_username_has_new_id_and_no_inherited_membership
    person = user
    team = group(person)
    request(:delete, user_path(person), status: 204)
    recreated = user
    refute_equal person.fetch("id"), recreated.fetch("id")
    assert_empty members(request(:get, group_path(team)))
    updated = request(:patch, group_path(team), body: patch({ "op" => "add", "path" => "members", "value" => [{ "value" => recreated.fetch("id") }] }))
    assert_equal [recreated.fetch("id")], members(updated)
  end

  def test_discovery_lists_both_resources_and_resolves_each_schema
    list = request(:get, "/scim/v2/ResourceTypes")
    assert_equal 2, list.fetch("totalResults")
    assert_equal 2, list.fetch("itemsPerPage")
    assert_equal 1, list.fetch("startIndex")
    assert_equal [GroupsHttpWire::LIST], list.fetch("schemas")
    types = list.fetch("Resources")
    assert_equal %w[Group User], types.map { |type| type.fetch("id") }.sort
    schemas = request(:get, "/scim/v2/Schemas")
    assert_equal 3, schemas.fetch("totalResults")
    assert_equal 3, schemas.fetch("itemsPerPage")
    assert_equal 1, schemas.fetch("startIndex")
    assert_equal [GroupsHttpWire::LIST], schemas.fetch("schemas")
    assert_equal (types.map { |type| type.fetch("schema") } + [ENTERPRISE]).sort,
      schemas.fetch("Resources").map { |schema| schema.fetch("id") }.sort
    types.each do |type|
      id = type.fetch("id")
      assert_equal "/#{id}s", type.fetch("endpoint")
      assert_equal(id == "User" ? [{ "schema" => ENTERPRISE, "required" => false }] : [], type.fetch("schemaExtensions"))
      assert_equal type, request(:get, "/scim/v2/ResourceTypes/#{id}")
      schema = request(:get, "/scim/v2/Schemas/#{type.fetch("schema")}")
      assert_equal schemas.fetch("Resources").find { |item| item.fetch("id") == type.fetch("schema") }, schema
      assert_equal type.fetch("schema"), schema.fetch("id")
      assert_equal type.fetch("schema"), UnifiedExperimentApplication.routes.recognize_path(
        "/scim/v2/Schemas/#{type.fetch("schema")}", method: :get).fetch(:id)
      assert_equal "unified_#{id.downcase}s", UnifiedExperimentApplication.routes.recognize_path(
        "/scim/v2#{type.fetch("endpoint")}", method: :get).fetch(:controller)
      assert_match(%r{/scim/v2/ResourceTypes/#{id}\z}, type.fetch("meta").fetch("location"))
    end
  end

  def test_discovery_describes_only_implemented_group_and_user_attributes
    group_schema = request(:get, "/scim/v2/Schemas/#{GroupsHttpWire::GROUP}")
    attributes = group_schema.fetch("attributes").to_h { |attr| [attr.fetch("name"), attr] }
    assert_equal %w[displayName members], attributes.keys.sort
    assert_equal true, attributes.fetch("displayName").fetch("required")
    assert_equal "complex", attributes.fetch("members").fetch("type")
    assert_equal true, attributes.fetch("members").fetch("multiValued")
    members = attributes.fetch("members").fetch("subAttributes").to_h { |attr| [attr.fetch("name"), attr] }
    assert_equal %w[type value], members.keys.sort
    assert_equal ["User"], members.fetch("type").fetch("canonicalValues")
    assert_equal "never", members.fetch("type").fetch("returned")
    person = user
    team = group(person)
    assert_equal attributes.keys.sort, (team.keys - %w[schemas id meta]).sort
    assert_equal ["value"], team.fetch("members").first.keys
    user_schema = request(:get, "/scim/v2/Schemas/#{UsersFixture::USER_SCHEMA}")
    user_attributes = user_schema.fetch("attributes").to_h { |attr| [attr.fetch("name"), attr] }
    assert_equal %w[active displayName emails locale name phoneNumbers title userName], user_attributes.keys.sort
    assert_equal %w[active userName], (person.keys - %w[schemas id meta]).sort
    assert_equal "complex", user_attributes.fetch("name").fetch("type")
    %w[emails phoneNumbers].each do |key|
      assert_equal true, user_attributes.fetch(key).fetch("multiValued")
      assert_equal %w[primary type value], user_attributes.fetch(key).fetch("subAttributes").map { |a| a.fetch("name") }.sort
    end
  end

  def test_general_capabilities_are_conservative_for_partial_support
    config = request(:get, "/scim/v2/ServiceProviderConfig")
    %w[patch filter bulk sort etag changePassword].each do |key|
      assert_equal false, config.fetch(key).fetch("supported"), key
    end
    assert_equal ["oauthbearertoken"], config.fetch("authenticationSchemes").map { |scheme| scheme.fetch("type") }
    assert_equal "ServiceProviderConfig", config.fetch("meta").fetch("resourceType")
    assert_equal 0, config.fetch("filter").fetch("maxResults")
  end

  def test_discovery_requires_same_authentication_and_exposes_no_tenant_data
    person = user("private-discovery@example.invalid")
    team = group(person, name: "Private Discovery Group")
    discovery_paths.each do |path|
      own = request(:get, path)
      %w[fixture-b fixture-a-two fixture-read-only].each do |token|
        assert_equal own, request(:get, path, token: token)
      end
      [nil, "unknown"].each do |token|
        error = request(:get, path, token: token, status: 401)
        assert_equal "401", error.fetch("status")
        assert_match(/Bearer/i, @session.response.headers.fetch("WWW-Authenticate"))
      end
      [person.fetch("id"), team.fetch("id"), person.fetch("userName"), team.fetch("displayName"), "fixture-a"].each do |private_value|
        refute_includes JSON.generate(own), private_value
      end
    end
  end

  def test_discovery_rejects_unknown_identifiers_and_unsupported_queries
    ["/scim/v2/ResourceTypes/Unknown", "/scim/v2/Schemas/unknown"].each do |path|
      assert_equal "404", request(:get, path, status: 404).fetch("status")
    end
    discovery_paths.each do |path|
      assert_equal "403", request(:get, "#{path}?filter=anything", status: 403).fetch("status")
      assert_equal "400", request(:get, "#{path}?id=forged", status: 400).fetch("status")
    end
  end

  def external_lookup(path, value, token: "fixture-a")
    query = URI.encode_www_form(filter: "externalId eq #{JSON.generate(value)}")
    request(:get, "#{path}?#{query}", token: token).fetch("Resources")
  end

  def test_external_user_identity_is_case_exact_scoped_and_survives_rename
    document = { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "person@example.invalid", "externalId" => "Source-123" }
    person = request(:post, USERS, body: document, status: 201)
    assert_equal "Source-123", person.fetch("externalId")
    %w[fixture-b fixture-a-two].each do |token|
      other = request(:post, USERS, body: document, status: 201, token: token)
      assert_equal [other.fetch("id")], external_lookup(USERS, "Source-123", token: token).map { |row| row.fetch("id") }
    end
    assert_equal [person.fetch("id")], external_lookup(USERS, "Source-123").map { |row| row.fetch("id") }
    assert_empty external_lookup(USERS, "source-123")
    updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => "userName", "value" => "renamed@example.invalid" }))
    assert_equal person.fetch("id"), updated.fetch("id")
    assert_equal "Source-123", updated.fetch("externalId")
    assert_equal [updated], external_lookup(USERS, "Source-123")
    updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => "externalId", "value" => "new-id" }))
    assert_equal person.fetch("id"), updated.fetch("id")
    assert_empty external_lookup(USERS, "Source-123")
    assert_equal [updated], external_lookup(USERS, "new-id")
    request(:delete, user_path(person), status: 204)
    assert_empty external_lookup(USERS, "new-id")
  end

  def test_external_group_identity_is_case_exact_scoped_and_atomic
    person = user
    document = group_document([person]).merge("externalId" => "Source-123")
    team = request(:post, GROUPS, body: document, status: 201)
    assert_equal "Source-123", team.fetch("externalId")
    %w[fixture-b fixture-a-two].each do |token|
      other = request(:post, GROUPS, body: group_document([]).merge("externalId" => "Source-123"), status: 201, token: token)
      assert_equal [other.fetch("id")], external_lookup(GROUPS, "Source-123", token: token).map { |row| row.fetch("id") }
    end
    assert_equal [team], external_lookup(GROUPS, "Source-123")
    assert_empty external_lookup(GROUPS, "source-123")
    updated = request(:patch, group_path(team), body: patch({ "op" => "replace", "path" => "displayName", "value" => "Renamed" }))
    assert_equal "Source-123", updated.fetch("externalId")
    assert_equal team.fetch("id"), updated.fetch("id")
    request(:patch, group_path(team), status: 400, body: patch(
      { "op" => "replace", "path" => "externalId", "value" => "new-id" },
      { "op" => "add", "path" => "members", "value" => [{ "value" => "missing" }] }))
    assert_equal updated, request(:get, group_path(team))
    assert_empty external_lookup(GROUPS, "new-id")
    updated = request(:patch, group_path(team), body: patch({ "op" => "replace", "path" => "externalId", "value" => "new-id" }))
    assert_equal [updated], external_lookup(GROUPS, "new-id")
    assert_empty external_lookup(GROUPS, "Source-123")
    request(:delete, group_path(team), status: 204)
    assert_empty external_lookup(GROUPS, "new-id")
  end

  def test_external_identity_optional_clear_replace_and_duplicate_policy
    user_doc = { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "first@example.invalid", "externalId" => "shared" }
    group_doc = group_document([]).merge("externalId" => "shared")
    [[USERS, user_doc, user_doc.merge("userName" => "second@example.invalid")], [GROUPS, group_doc, group_doc]].each do |path, first_doc, second_doc|
      first = request(:post, path, body: first_doc, status: 201)
      second = request(:post, path, body: second_doc, status: 201)
      assert_equal [first.fetch("id"), second.fetch("id")].sort,
        external_lookup(path, "shared").map { |row| row.fetch("id") }.sort
      target = "#{path}/#{first.fetch("id")}"
      updated = request(:put, target, body: first_doc.merge("externalId" => "new"))
      assert_equal first.fetch("id"), updated.fetch("id")
      assert_equal "new", updated.fetch("externalId")
      cleared = request(:patch, target, body: patch({ "op" => "remove", "path" => "externalId" }))
      refute cleared.key?("externalId")
      assert_empty external_lookup(path, "new")
      updated = request(:patch, target, body: patch({ "op" => "add", "value" => { "externalId" => "restored" } }))
      assert_equal "restored", updated.fetch("externalId")
      cleared = request(:put, target, body: first_doc.reject { |key, _| key == "externalId" })
      refute cleared.key?("externalId")
      assert_empty external_lookup(path, "restored")
      assert_equal [second], external_lookup(path, "shared")
    end
  end

  def test_invalid_external_identity_does_not_mutate_resources
    [[USERS, { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "first@example.invalid", "externalId" => "original" }],
      [GROUPS, group_document([]).merge("externalId" => "original")]].each do |path, doc|
      row = request(:post, path, body: doc, status: 201)
      target = "#{path}/#{row.fetch("id")}"
      ["", "  ", 12, [], {}, "a\u0000b", "x" * 1025].each do |invalid|
        request(:post, path, status: 400, body: doc.merge("externalId" => invalid))
        request(:put, target, status: 400, body: doc.merge("externalId" => invalid))
        request(:patch, target, status: 400, body: patch({ "op" => "replace", "path" => "externalId", "value" => invalid }))
        assert_equal row, request(:get, target)
      end
      request(:patch, target, status: 400, body: patch(
        { "op" => "replace", "path" => "externalId", "value" => "new-id" },
        { "op" => "replace", "path" => "id", "value" => "forged" }))
      assert_equal row, request(:get, target)
      assert_empty external_lookup(path, "new-id")
      %w[fixture-b fixture-a-two].each do |token|
        request(:patch, target, token: token, status: 404, body: patch({ "op" => "replace", "path" => "externalId", "value" => "forged" }))
      end
      assert_equal [row], external_lookup(path, "original")
    end
  end

  def profile_document
    { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => "profile@example.invalid",
      "name" => { "givenName" => "Ada", "familyName" => "Example" },
      "displayName" => "Ada Example", "title" => "Engineer", "locale" => "en-GB",
      "emails" => [{ "value" => "ada@example.invalid", "type" => "work", "primary" => true }],
      "phoneNumbers" => [{ "value" => "+12025550123", "type" => "work" }] }
  end

  def test_profile_attributes_round_trip_and_are_scoped
    doc = profile_document
    person = request(:post, USERS, body: doc, status: 201)
    doc.except("schemas").each { |key, value| assert_equal value, person.fetch(key), key }
    assert_equal person, request(:get, user_path(person))
    assert_equal person, request(:get, USERS).fetch("Resources").sole
    %w[fixture-b fixture-a-two].each do |token|
      request(:get, user_path(person), token: token, status: 404)
      assert_empty request(:get, USERS, token: token).fetch("Resources")
    end
  end

  def test_profile_patch_and_put_preserve_id_and_clear_omitted_optional_values
    person = request(:post, USERS, body: profile_document, status: 201)
    updated = request(:patch, user_path(person), body: patch(
      { "op" => "replace", "path" => "name.givenName", "value" => "Grace" },
      { "op" => "replace", "value" => { "title" => "Principal", "displayName" => "Grace Example" } },
      { "op" => "remove", "path" => "phoneNumbers" },
      { "op" => "replace", "path" => "emails", "value" => [{ "value" => "grace@example.invalid" }] }))
    assert_equal({ "givenName" => "Grace", "familyName" => "Example" }, updated.fetch("name"))
    assert_equal "Principal", updated.fetch("title")
    assert_equal "Grace Example", updated.fetch("displayName")
    assert_equal [{ "value" => "grace@example.invalid" }], updated.fetch("emails")
    refute updated.key?("phoneNumbers")
    assert_equal person.fetch("id"), updated.fetch("id")
    replaced = request(:put, user_path(person), body: profile_document.slice("schemas", "userName", "locale"))
    assert_equal person.fetch("id"), replaced.fetch("id")
    %w[name title displayName emails phoneNumbers].each { |key| refute replaced.key?(key) }
  end

  def test_profile_validation_rejects_invalid_types_and_rolls_back_entire_patch
    person = request(:post, USERS, body: profile_document, status: 201)
    invalid = [ ["displayName", 42], ["name", { "givenName" => false }],
      ["emails", [{ "value" => "a@example.invalid", "primary" => "true" }]],
      ["emails", [{ "value" => "a@example.invalid", "primary" => true }, { "value" => "b@example.invalid", "primary" => true }]],
      ["phoneNumbers", { "value" => "123" }] ]
    invalid.each do |key, value|
      request(:post, USERS, status: 400, body: profile_document.merge("userName" => "other@example.invalid", key => value))
      request(:put, user_path(person), status: 400, body: profile_document.merge(key => value))
      request(:patch, user_path(person), status: 400, body: patch(
        { "op" => "replace", "path" => "title", "value" => "Changed" },
        { "op" => "replace", "path" => key, "value" => value }))
      assert_equal person, request(:get, user_path(person))
    end
    request(:patch, user_path(person), status: 400, body: patch(
      { "op" => "replace", "path" => 'emails[type eq "work"].value', "value" => "other@example.invalid" }))
    assert_equal person, request(:get, user_path(person))
  end

  def test_profile_attributes_do_not_change_identity_or_grant_access
    person = request(:post, USERS, status: 201, body: profile_document.merge(
      "password" => "synthetic-not-stored", "roles" => [{ "value" => "admin" }]))
    %w[password roles].each { |key| refute person.key?(key) }
    updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => "emails", "value" => [{ "value" => "new@example.invalid" }] }))
    assert_equal person.fetch("userName"), updated.fetch("userName")
    assert_equal person.fetch("id"), updated.fetch("id")
    assert_equal person.fetch("active"), updated.fetch("active")
    request(:patch, user_path(person), status: 403, token: "fixture-read-only", body: patch({ "op" => "replace", "path" => "title", "value" => "Other" }))
  end

  def test_profile_add_and_remove_subattributes_and_primary_selection
    person = request(:post, USERS, body: profile_document, status: 201)
    updated = request(:patch, user_path(person), body: patch(
      { "op" => "add", "path" => "emails", "value" => [{ "value" => "new@example.invalid", "primary" => true }] },
      { "op" => "remove", "path" => "name.familyName" },
      { "op" => "add", "path" => "name.middleName", "value" => "M" }))
    assert_equal({ "givenName" => "Ada", "middleName" => "M" }, updated.fetch("name"))
    assert_equal [false, true], updated.fetch("emails").map { |email| email["primary"] }
    assert_equal ["ada@example.invalid", "new@example.invalid"], updated.fetch("emails").map { |email| email.fetch("value") }
    updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => "emails", "value" => [] }))
    refute updated.key?("emails")
  end

  ENTERPRISE = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User"

  def enterprise_document(name, fields)
    { "schemas" => [UsersFixture::USER_SCHEMA, ENTERPRISE], "userName" => name, ENTERPRISE => fields }
  end

  def test_enterprise_round_trip_and_scoped_manager
    boss = user("boss@example.invalid")
    fields = { "employeeNumber" => "0001", "costCenter" => "R&D", "organization" => "Client supplied",
      "division" => "Product", "department" => "Engineering", "manager" => { "value" => boss.fetch("id") } }
    person = request(:post, USERS, status: 201, body: enterprise_document("employee@example.invalid", fields))
    assert_includes person.fetch("schemas"), ENTERPRISE
    assert_equal fields.merge("manager" => fields.fetch("manager").merge("$ref" => user_path(boss))), person.fetch(ENTERPRISE)
    assert_equal person, request(:get, user_path(person))
    assert_equal person, request(:get, USERS).fetch("Resources").find { |row| row["id"] == person["id"] }
    %w[fixture-b fixture-a-two].each do |token|
      request(:post, USERS, status: 400, token: token, body: enterprise_document("foreign@example.invalid", fields))
      assert_empty request(:get, USERS, token: token).fetch("Resources")
    end
  end

  def test_enterprise_patch_replace_and_rollback
    boss = user("boss@example.invalid")
    person = request(:post, USERS, status: 201, body: enterprise_document("employee@example.invalid", { "department" => "Old" }))
    updated = request(:patch, user_path(person), body: patch(
      { "op" => "replace", "path" => "#{ENTERPRISE}:department", "value" => "New" },
      { "op" => "add", "path" => "#{ENTERPRISE}:manager.value", "value" => boss.fetch("id") },
      { "op" => "add", "value" => { ENTERPRISE => { "costCenter" => "CC01" } } }))
    assert_equal "New", updated.fetch(ENTERPRISE).fetch("department")
    assert_equal "CC01", updated.fetch(ENTERPRISE).fetch("costCenter")
    assert_equal boss.fetch("id"), updated.fetch(ENTERPRISE).fetch("manager").fetch("value")
    ["missing", person.fetch("id")].each do |id|
      request(:patch, user_path(person), status: 400, body: patch(
        { "op" => "replace", "path" => "#{ENTERPRISE}:department", "value" => "Broken" },
        { "op" => "replace", "path" => "#{ENTERPRISE}:manager.value", "value" => id }))
      assert_equal updated, request(:get, user_path(person))
    end
    cleared = request(:patch, user_path(person), body: patch({ "op" => "remove", "path" => "#{ENTERPRISE}:manager" }))
    refute cleared.fetch(ENTERPRISE).key?("manager")
    replaced = request(:put, user_path(person), body: { "schemas" => [UsersFixture::USER_SCHEMA], "userName" => person.fetch("userName") })
    refute replaced.key?(ENTERPRISE)
    refute_includes replaced.fetch("schemas"), ENTERPRISE
    assert_equal person.fetch("id"), replaced.fetch("id")
  end

  def test_enterprise_manager_cleanup_and_no_external_reference
    boss = user("boss@example.invalid")
    doc = enterprise_document("employee@example.invalid", { "manager" => { "value" => boss.fetch("id") } })
    person = request(:post, USERS, status: 201, body: doc)
    request(:patch, user_path(person), status: 400, body: patch({ "op" => "replace", "path" => "#{ENTERPRISE}:manager", "value" => { "value" => boss.fetch("id"), "$ref" => "https://example.invalid/forged" } }))
    assert_equal person, request(:get, user_path(person))
    request(:patch, user_path(boss), body: patch({ "op" => "replace", "path" => "active", "value" => false }))
    assert_equal person, request(:get, user_path(person))
    request(:delete, user_path(boss), status: 204)
    cleared = request(:get, user_path(person))
    refute cleared.key?(ENTERPRISE)
    refute_includes cleared.fetch("schemas"), ENTERPRISE
  end

  def test_enterprise_invalid_values_and_read_only_metadata
    boss = user("boss@example.invalid")
    doc = enterprise_document("employee@example.invalid", { "department" => "Engineering", "manager" => { "value" => boss.fetch("id"), "displayName" => "Untrusted" } })
    person = request(:post, USERS, status: 201, body: doc)
    refute person.fetch(ENTERPRISE).fetch("manager").key?("displayName")
    [42, { "employeeNumber" => 123 }, { "department" => "x" * 1025 }, { "manager" => { "$ref" => user_path(boss) } }].each do |value|
      request(:put, user_path(person), status: 400, body: doc.merge(ENTERPRISE => value))
      assert_equal person, request(:get, user_path(person))
    end
    request(:patch, user_path(person), status: 400, body: patch({ "op" => "replace", "path" => "#{ENTERPRISE}:manager.displayName", "value" => "Forged" }))
    assert_equal person, request(:get, user_path(person))
    request(:post, USERS, status: 400, body: doc.merge("schemas" => [UsersFixture::USER_SCHEMA], "userName" => "no-schema@example.invalid"))
  end

  def test_enterprise_manager_cleanup_rolls_back_with_group_failure
    boss = user("boss@example.invalid")
    person = request(:post, USERS, status: 201, body: enterprise_document("employee@example.invalid", { "manager" => { "value" => boss.fetch("id") }, "department" => "Engineering" }))
    team = group(boss)
    UnifiedHttpFixture.host.groups_storage.after_replace = -> { raise IOError, "Synthetic failure" }
    request(:delete, user_path(boss), status: 500)
    assert_equal boss, request(:get, user_path(boss))
    assert_equal person, request(:get, user_path(person))
    assert_equal team, request(:get, group_path(team))
    UnifiedHttpFixture.host.groups_storage.after_replace = nil
    request(:delete, user_path(boss), status: 204)
    assert_equal({ "department" => "Engineering" }, request(:get, user_path(person)).fetch(ENTERPRISE))
    assert_empty members(request(:get, group_path(team)))
  end

  def test_enterprise_extension_can_be_cleared_and_manager_is_not_a_group
    person = request(:post, USERS, status: 201, body: enterprise_document("employee@example.invalid", { "department" => "Engineering", "costCenter" => "A" }))
    team = group(person)
    request(:patch, user_path(person), status: 400, body: patch({ "op" => "add", "path" => "#{ENTERPRISE}:manager.value", "value" => team.fetch("id") }))
    assert_equal person, request(:get, user_path(person))
    updated = request(:patch, user_path(person), body: patch({ "op" => "replace", "path" => ENTERPRISE, "value" => { "costCenter" => nil, "department" => "New" } }))
    assert_equal({ "department" => "New" }, updated.fetch(ENTERPRISE))
    cleared = request(:patch, user_path(person), body: patch({ "op" => "remove", "path" => ENTERPRISE }))
    refute cleared.key?(ENTERPRISE)
    refute_includes cleared.fetch("schemas"), ENTERPRISE
  end

  def test_enterprise_discovery_declares_optional_extension
    type = request(:get, "/scim/v2/ResourceTypes/User")
    assert_equal [{ "schema" => ENTERPRISE, "required" => false }], type.fetch("schemaExtensions")
    schema = request(:get, "/scim/v2/Schemas/#{ENTERPRISE}")
    assert_equal ENTERPRISE, schema.fetch("id")
    assert_equal %w[costCenter department division employeeNumber manager organization], schema.fetch("attributes").map { |a| a.fetch("name") }.sort
    manager = schema.fetch("attributes").find { |a| a["name"] == "manager" }
    assert_equal "complex", manager.fetch("type")
    assert_equal ["User"], manager.fetch("subAttributes").find { |a| a["name"] == "$ref" }.fetch("referenceTypes")
  end

  # Bounded Okta OIN and AIW request shapes, not live provider acceptance.
  def test_okta_oin_group_echoed_id_and_member_display
    person = user
    team = group(person)
    peer = user("peer@example.invalid")
    renamed = request(:patch, group_path(team), body: patch(
      { "op" => "replace", "value" => { "id" => team.fetch("id"), "displayName" => "Renamed" } }))
    assert_equal "Renamed", renamed.fetch("displayName")
    assert_equal team.fetch("id"), renamed.fetch("id")
    assert_equal members(team), members(renamed)
    updated = request(:patch, group_path(team), body: patch(
      { "op" => "replace", "path" => "members", "value" => [
        { "value" => peer.fetch("id"), "display" => "untrusted-label" }] }))
    assert_equal [peer.fetch("id")], members(updated)
    refute_includes JSON.generate(updated), "untrusted-label"
    request(:patch, group_path(team), status: 400, body: patch(
      { "op" => "replace", "path" => "displayName", "value" => "Not committed" },
      { "op" => "replace", "value" => { "id" => "forged", "displayName" => "Forged" } }))
    foreign = user(token: "fixture-b")
    request(:patch, group_path(team), status: 400, body: patch(
      { "op" => "add", "path" => "members", "value" => [{ "value" => foreign.fetch("id"), "display" => "peer" }] }))
    request(:patch, group_path(team), status: 400, body: patch(
      { "op" => "add", "path" => "members", "value" => [{ "value" => person.fetch("id"), "display" => {} }] }))
    assert_equal updated, request(:get, group_path(team))
  end

  def test_okta_aiw_group_put_and_user_put_deactivation
    person = user
    team = group(person)
    body = group_document([person], name: "Renamed").merge("id" => team.fetch("id"))
    body["members"].first["display"] = "ignored"
    updated = request(:put, group_path(team), body: body)
    assert_equal team.fetch("id"), updated.fetch("id")
    assert_equal "Renamed", updated.fetch("displayName")
    assert_equal members(team), members(updated)
    request(:put, group_path(team), status: 400, body: body.merge("id" => "forged"))
    request(:post, GROUPS, status: 400, body: body)
    assert_equal updated, request(:get, group_path(team))
    inactive = request(:put, user_path(person), body: person.merge("active" => false))
    assert_equal false, inactive.fetch("active")
    assert_equal person.fetch("id"), inactive.fetch("id")
    assert_equal members(team), members(request(:get, group_path(team)))
    request(:put, user_path(person), status: 400, body: person.merge("id" => "forged"))
    assert_equal inactive, request(:get, user_path(person))
  end

  def test_okta_contact_display_is_non_authoritative
    doc = profile_document
    doc["emails"].first["display"] = "untrusted-label"
    person = request(:post, USERS, body: doc, status: 201)
    assert_equal doc.fetch("emails").first.fetch("value"), person.fetch("emails").first.fetch("value")
    refute_includes JSON.generate(person), "untrusted-label"
    assert_equal person, request(:get, user_path(person))
    request(:put, user_path(person), status: 400, body: doc.merge("emails" => [{ "value" => "x@example.invalid", "display" => {} }]))
    assert_equal person, request(:get, user_path(person))
  end

  def test_okta_import_pagination_is_stable_and_scoped
    expected = { USERS => [], GROUPS => [] }
    101.times do |index|
      expected[USERS] << user("import-#{index}@example.invalid").fetch("id")
      expected[GROUPS] << group(name: "Import #{index}").fetch("id")
    end
    user(token: "fixture-b")
    group(token: "fixture-a-two")
    expected.each do |path, ids|
      first = request(:get, "#{path}?startIndex=1&count=100")
      second = request(:get, "#{path}?startIndex=101&count=100")
      repeated = request(:get, "#{path}?startIndex=1&count=100")
      first_ids = first.fetch("Resources").map { |r| r.fetch("id") }
      second_ids = second.fetch("Resources").map { |r| r.fetch("id") }
      assert_equal ids.sort, (first_ids + second_ids).sort
      assert_equal first, repeated
      assert_equal [101, 1, 100], first.values_at("totalResults", "startIndex", "itemsPerPage")
      assert_equal [101, 101, 1], second.values_at("totalResults", "startIndex", "itemsPerPage")
      empty = request(:get, "#{path}?startIndex=102&count=100")
      assert_equal [101, 102, 0], empty.values_at("totalResults", "startIndex", "itemsPerPage")
      assert_empty empty.fetch("Resources")
      count_only = request(:get, "#{path}?startIndex=1&count=0")
      assert_equal [101, 1, 0], count_only.values_at("totalResults", "startIndex", "itemsPerPage")
      assert_empty count_only.fetch("Resources")
    end
  end

  private

  def discovery_paths
    ["/scim/v2/ServiceProviderConfig", "/scim/v2/ResourceTypes", "/scim/v2/ResourceTypes/User",
      "/scim/v2/ResourceTypes/Group", "/scim/v2/Schemas",
      "/scim/v2/Schemas/#{UsersFixture::USER_SCHEMA}", "/scim/v2/Schemas/#{GroupsHttpWire::GROUP}", "/scim/v2/Schemas/#{ENTERPRISE}"]
  end

end
