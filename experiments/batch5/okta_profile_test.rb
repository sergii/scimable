# frozen_string_literal: true

require_relative '../batch3/acceptance_test'

# Add optional host columns only in this disposable acceptance database.
ActiveRecord::Base.connection_pool.with_connection do |db|
  db.add_column :scim_users, :external_id, :string, **(db.adapter_name == "PostgreSQL" ? { collation: "C" } : {})
  db.add_column :scim_users, :scim_profile, :json, null: false, default: {}
  db.add_index :scim_users, %i[tenant_key directory_key external_id]
end
CRMable::User.reset_column_information

class OktaProfileStorageTest < Minitest::Test
  include Batch3Lab

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |scope| CRMable::Directory.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key) }
    @errors = []
    @authorized = []
    auth = Scimable::Authentication.new(verify: ->(token) {
      scope = SCOPES[token]
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token,
        compatibility_profile: token == "a" ? :okta : :strict_rfc) if scope
    })
    config = Scimable::RailsIntegration.configure(authentication: auth, authorize_discovery: ->(**) { true },
      authorize: ->(**args) { @authorized << args[:payload]; true }, directory: CRMable::Directory,
      membership: CRMable::Membership, ignore_okta_create_password: true,
      on_error: ->(error, _) { @errors << error.class.name }) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key,
        active: :active, external_id: :external_id, profile: :scim_profile
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end
    @app = config.build(mount_path: ROOT)
  end

  def fixture
    { "schemas" => [USER], "userName" => "synthetic@example.test",
      "name" => { "givenName" => "Synthetic", "familyName" => "User" },
      "emails" => [{ "primary" => true, "value" => "synthetic@example.test", "type" => "work" }],
      "displayName" => "Synthetic User", "locale" => "en_US", "externalId" => "External-A",
      "groups" => [], "password" => "synthetic-placeholder", "active" => true }
  end

  def request(method, path, data: nil, token: "a", expected: 200)
    result = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: data ? JSON.generate(data) : "")
    assert_equal expected, result.status, "#{method} #{result.body} #{@errors.join(', ')}"
    refute_includes result.body, "synthetic-placeholder"
    result.body.empty? ? nil : JSON.parse(result.body)
  end

  def patch(path, *operations, **options)
    request("PATCH", path, data: { schemas: [PATCH], Operations: operations }, **options)
  end

  def test_round_trip_and_scope
    created = request("POST", "/Users", data: fixture, expected: 201)
    id = created.fetch("id")
    path = "/Users/#{id}"
    expected = fixture.except("password", "schemas")
    assert_equal expected, created.slice(*expected.keys)
    assert_equal expected, request("GET", path).slice(*expected.keys)
    record = CRMable::User.find_by!(scim_id: id)
    assert_equal "External-A", record.external_id
    assert_equal expected.slice("name", "emails", "displayName", "locale"), record.scim_profile
    refute_includes JSON.generate(@authorized), "synthetic-placeholder"
    refute_includes JSON.generate(record.attributes), "synthetic-placeholder"
    request("POST", "/Users", data: fixture, expected: 409)
    request("POST", "/Users", data: fixture, token: "b", expected: 400)
    sibling = request("POST", "/Users", data: fixture.except("password"), token: "b", expected: 201)
    assert_equal [id], request("GET", "/Users?#{URI.encode_www_form(filter: 'externalId eq "External-A"')}").fetch("Resources").map { |row| row.fetch("id") }
    assert_empty request("GET", "/Users?#{URI.encode_www_form(filter: 'externalId eq "external-a"')}").fetch("Resources")
    request("GET", path, token: "b", expected: 404)
    request("GET", "/Users/#{sibling.fetch('id')}", expected: 404)
    echoed = created.merge("name" => { "givenName" => "Provider update", "familyName" => "User" },
      "meta" => { "resourceType" => "User", "location" => "https://example.test/untrusted-location" })
    replaced = request("PUT", path, data: echoed)
    assert_equal "Provider update", replaced.dig("name", "givenName")
    assert_equal id, replaced.fetch("id")
    assert_equal created.fetch("meta"), replaced.fetch("meta")
    assert_equal replaced, request("GET", path)
    assert_equal "Provider update", record.reload.scim_profile.dig("name", "givenName")
    refute_includes JSON.generate(@authorized), "untrusted-location"
    refute_includes JSON.generate(record.attributes), "untrusted-location"
    request("PUT", path, data: echoed.merge("id" => sibling.fetch("id")), expected: 400)
    request("PUT", path, data: echoed, token: "b", expected: 400)
    assert_equal replaced, request("GET", path)
    changed = patch(path, { op: "replace", path: "name.givenName", value: "Changed" },
      { op: "replace", path: "externalId", value: "External-B" })
    assert_equal "Changed", changed.dig("name", "givenName")
    assert_equal "External-B", changed.fetch("externalId")
    assert_equal changed, request("GET", path)
    patch(path, { op: "replace", path: "displayName", value: "Rollback" },
      { op: "replace", path: "password", value: "synthetic-placeholder" }, expected: 400)
    assert_equal "Synthetic User", request("GET", path).fetch("displayName")
    request("PUT", path, data: fixture, expected: 400)
    replaced = request("PUT", path, data: fixture.except("password", "externalId", "emails").merge("displayName" => "Replaced"))
    assert_equal "Replaced", replaced.fetch("displayName")
    refute replaced.key?("externalId")
    refute replaced.key?("emails")
    assert_nil record.reload.external_id
    refute record.scim_profile.key?("emails")
    assert_equal replaced, request("GET", path)
    assert_equal 2, CRMable::User.count
  end
  # Shape-only observation from the real Okta Group PATCH failure on 2026-12-13.
  # IDs and names are synthetic. The storage path is the same as CRMable's lab.
  def test_okta_pathless_group_replace_echoes_matching_id_only
    person = request("POST", "/Users", data: fixture, expected: 201)
    group = request("POST", "/Groups", data: { schemas: [GROUP], displayName: "Team", members: [{ value: person.fetch("id") }] }, expected: 201)
    id = group.fetch("id")
    path = "/Groups/#{id}"
    echo = { op: "replace", value: { id: id, displayName: "Team" } }
    assert_equal group, patch(path, echo)
    renamed = patch(path, { op: "replace", value: { id: id, displayName: "Renamed" } })
    assert_equal group.merge("displayName" => "Renamed"), renamed
    assert_equal renamed, request("GET", path)
    patch(path, { op: "replace", path: "displayName", value: "Rollback" },
      { op: "replace", value: { id: "different-group", displayName: "Wrong" } }, expected: 400)
    patch(path, { op: "replace", path: "id", value: id }, expected: 400)
    patch(path, { op: "replace", value: { "id" => id, "ID" => id, "displayName" => "Wrong" } }, expected: 400)
    assert_equal renamed, request("GET", path)
    assert_equal 1, CRMable::Membership.count
    other = request("POST", "/Groups", token: "b", data: { schemas: [GROUP], displayName: "Other" }, expected: 201)
    other_id = other.fetch("id")
    other_path = "/Groups/#{other_id}"
    error = patch(other_path, { op: "replace", value: { id: other_id, displayName: "Wrong" } }, token: "b", expected: 400)
    assert_equal "mutability", error.fetch("scimType")
    assert_equal other, request("GET", other_path, token: "b")
    patch(path, { op: "replace", value: { id: other_id, displayName: "Wrong" } }, expected: 400)
    patch(other_path, { op: "replace", value: { id: other_id, displayName: "Wrong" } }, expected: 404)
    assert_equal renamed, request("GET", path)
    assert_equal other, request("GET", other_path, token: "b")
  end
  # Reconstructed from the redacted live Okta PATCH in run #7.
  def test_okta_add_member_ignores_display_but_enforces_scope
    person = request("POST", "/Users", data: fixture, expected: 201)
    foreign = request("POST", "/Users", token: "b", data: fixture.except("password"), expected: 201)
    group = request("POST", "/Groups", data: { schemas: [GROUP], displayName: "Team" }, expected: 201)
    path = "/Groups/#{group.fetch('id')}"
    operation = { op: "add", path: "members", value: [{ value: person.fetch("id"), display: "Ignored label" }] }
    changed = patch(path, operation)
    assert_equal [{ "value" => person.fetch("id") }], changed.fetch("members")
    assert_equal changed, patch(path, operation)
    assert_equal changed, request("GET", path)
    assert_equal 1, CRMable::Membership.count
    patch(path, { op: "replace", path: "displayName", value: "Rollback" },
      { op: "add", path: "members", value: [{ value: foreign.fetch("id"), display: "Ignored label" }] }, expected: 400)
    assert_equal changed, request("GET", path)
    refute_includes JSON.generate(changed), "Ignored label"
    strict_group = request("POST", "/Groups", token: "b", data: { schemas: [GROUP], displayName: "Strict" }, expected: 201)
    strict_path = "/Groups/#{strict_group.fetch('id')}"
    patch(strict_path, { op: "add", path: "members", value: [{ value: foreign.fetch("id"), display: "Ignored label" }] }, token: "b", expected: 400)
    assert_equal strict_group, request("GET", strict_path, token: "b")
    assert_equal 1, CRMable::Membership.count
  end
end
