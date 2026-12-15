# frozen_string_literal: true

require_relative "../batch3/acceptance_test"

ActiveRecord::Base.connection_pool.with_connection do |db|
  db.add_column :scim_users, :scim_extensions, :json, null: false, default: {}
  db.add_column :scim_users, :scim_profile, :json, null: false, default: {}
end
CRMable::User.reset_column_information

class Batch5CustomExtensionsTest < Minitest::Test
  include Batch3Lab
  EXT = "urn:example:scim:extension:badge:2.0:User"
  OTHER = "urn:example:scim:extension:other:2.0:User"
  P = Scimable::Protocol

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |scope| CRMable::Directory.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key) }
    @schema = P::SchemaDefinition.define(id: EXT, name: "Badge") do |s|
      s.attribute("userName")
      s.attribute("level", type: "integer")
      s.attribute("enabled", type: "boolean")
      s.attribute("contacts", type: "complex", multi_valued: true) do |c|
        c.attribute("type")
        c.attribute("value")
      end
    end
    @other = P::SchemaDefinition.define(id: OTHER, name: "Other") { |s| s.attribute("level") }
    @app = build([@schema, @other])
  end

  def build(schemas, limit: 10)
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize: ->(**) { true },
      authorize_discovery: ->(**) { true }, directory: CRMable::Directory, membership: CRMable::Membership) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active,
        profile: :scim_profile, extensions: schemas.empty? ? nil : :scim_extensions, extension_schemas: schemas, document_filter_limit: limit
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end.build(mount_path: ROOT)
  end

  def request(method, path, token: "a", body: nil, expected: 200)
    result = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, result.status, result.body
    JSON.parse(result.body) unless result.body.empty?
  end

  def create
    request("POST", "/Users", expected: 201, body: { "schemas" => [USER, EXT, OTHER], "userName" => "Alice",
      EXT => { "USERNAME" => "badge", "level" => 7, "enabled" => false,
        "contacts" => [{ "TYPE" => "work", "value" => "old" }] }, OTHER => { "level" => "different" } })
  end

  def patch(id, *operations, expected: 200)
    request("PATCH", "/Users/#{id}", body: { schemas: [PATCH], Operations: operations }, expected: expected)
  end

  def test_extension_discovery_roundtrip_projection_and_patch
    doc = create
    id = doc.fetch("id")
    assert_equal "Alice", doc.fetch("userName")
    assert_equal "badge", doc.dig(EXT, "userName")
    assert_equal false, doc.dig(EXT, "enabled")
    assert_equal "different", doc.dig(OTHER, "level")
    assert_equal doc, request("GET", "/Users/#{id}")
    assert_equal EXT, request("GET", "/Schemas/#{EXT}").fetch("id")
    assert_includes request("GET", "/ResourceTypes/User").fetch("schemaExtensions"), { "schema" => EXT, "required" => false }
    changed = patch(id, { op: "replace", path: "#{EXT}:level", value: 8 },
      { op: "replace", path: "#{EXT}:contacts[type eq \"work\"].value", value: "new" })
    assert_equal 8, changed.dig(EXT, "level")
    assert_equal "new", changed.dig(EXT, "contacts", 0, "value")
    assert_equal "different", changed.dig(OTHER, "level")
    projected = request("GET", "/Users/#{id}?#{URI.encode_www_form(attributes: "#{EXT}:level")}")
    assert_equal({ "level" => 8 }, projected.fetch(EXT))
    refute projected.key?(OTHER)
    request("GET", "/Users/#{id}", token: "b", expected: 404)
    patch(id, { op: "remove", path: EXT })
    refute request("GET", "/Users/#{id}").key?(EXT)
    request("PUT", "/Users/#{id}", body: { schemas: [USER], userName: "Alice" })
    refute request("GET", "/Users/#{id}").key?(OTHER)
  end

  def test_selected_complex_add_and_ordered_extension_patch_are_atomic
    id = create.fetch("id")
    selector = "#{EXT}:contacts[type eq \"work\"]"
    changed = patch(id, { op: "add", path: selector, value: { "VALUE" => "new" } },
      { op: "add", value: { OTHER => { "level" => "updated" } } },
      { op: "replace", path: "#{EXT}:level", value: 8 })
    assert_equal [{ "type" => "work", "value" => "new" }], changed.dig(EXT, "contacts")
    assert_equal "updated", changed.dig(OTHER, "level")
    assert_equal 8, changed.dig(EXT, "level")
    error = patch(id, { op: "remove", path: OTHER },
      { op: "add", path: "#{EXT}:contacts[type eq \"missing\"]", value: { "value" => "x" } }, expected: 400)
    assert_equal "noTarget", error.fetch("scimType")
    assert_equal changed, request("GET", "/Users/#{id}")
    error = patch(id, { op: "replace", path: "#{EXT}:level", value: 9 },
      { op: "remove", path: "active" }, expected: 400)
    assert_equal "mutability", error.fetch("scimType")
    assert_equal changed, request("GET", "/Users/#{id}")
    persisted = CRMable::User.find_by!(scim_id: id).scim_extensions
    assert_equal changed.fetch(EXT), persisted.fetch(EXT)
    assert_equal changed.fetch(OTHER), persisted.fetch(OTHER)
  end

  def test_invalid_values_and_atomic_rollback
    id = create.fetch("id")
    patch(id, { op: "replace", path: "#{EXT}:level", value: 8 },
      { op: "replace", path: "#{EXT}:enabled", value: "true" }, expected: 400)
    assert_equal 7, request("GET", "/Users/#{id}").dig(EXT, "level")
    [{ "schemas" => [USER], EXT => { level: 1 } },
      { "schemas" => [USER, EXT], EXT => { level: "1" } },
      { "schemas" => [USER, EXT], EXT => { unknown: 1 } },
      { "schemas" => [USER, EXT], EXT => { "level" => 1, "LEVEL" => 2 } }].each do |bad|
      request("POST", "/Users", expected: 400, body: bad.merge("userName" => "Rejected"))
    end
    assert_equal 1, CRMable::User.count
  end

  def filtered(expression, token: "a", count: 100, start: 1, expected: 200)
    request("GET", "/Users?#{URI.encode_www_form(filter: expression, count: count, startIndex: start)}", token: token, expected: expected)
  end

  def test_mapped_document_filters_preserve_correlation_scope_and_paging
    first = create.fetch("id")
    payload = { "schemas" => [USER, EXT], "userName" => "Bob", "name" => { "givenName" => "Straße" },
      "emails" => [{ "type" => "work", "value" => "bob@work.test" }, { "type" => "home", "value" => "bob@home.test" }],
      EXT => { "level" => 7, "contacts" => [{ "type" => "work", "value" => "new" }, { "type" => "home", "value" => "old" }] } }
    second = request("POST", "/Users", body: payload, expected: 201).fetch("id")
    foreign = request("POST", "/Users", token: "b", body: payload, expected: 201).fetch("id")
    assert_equal [second], filtered('name.givenName eq "STRASSE"').fetch("Resources").map { |row| row.fetch("id") }
    assert_equal [foreign], filtered('emails.value eq "BOB@HOME.TEST"', token: "b").fetch("Resources").map { |row| row.fetch("id") }
    assert_equal [second], filtered('emails[type eq "work" and value eq "bob@work.test"]').fetch("Resources").map { |row| row.fetch("id") }
    assert_empty filtered('emails[type eq "work" and value eq "bob@home.test"]').fetch("Resources")
    assert_equal [first], filtered("#{EXT}:contacts[type eq \"work\" and value eq \"old\"]").fetch("Resources").map { |row| row.fetch("id") }
    assert_equal [first], filtered("#{EXT}:level eq 7 and active eq true and #{EXT}:enabled eq false").fetch("Resources").map { |row| row.fetch("id") }
    assert_equal 2, filtered("#{EXT}:level eq 7", count: 0).fetch("totalResults")
    pages = [1, 2].flat_map { |start| filtered("#{EXT}:level eq 7", count: 1, start: start).fetch("Resources") }
    assert_equal [first, second].sort, pages.map { |row| row.fetch("id") }.sort
    filtered("#{EXT}:level eq 7 or meta.location pr", expected: 400)
  end

  def test_document_filter_opt_in_and_scope_limit
    create
    request("POST", "/Users", body: { schemas: [USER], userName: "Bob" }, expected: 201)
    @app = build([@schema, @other], limit: 1)
    error = filtered("#{EXT}:level eq 7", expected: 400)
    assert_equal "tooMany", error.fetch("scimType")
    assert_equal 1, filtered('userName eq "Alice"').fetch("totalResults")
    @app = build([@schema, @other], limit: nil)
    filtered("#{EXT}:level eq 7", expected: 400)
    assert_raises(ArgumentError) { build([@schema], limit: 501) }
  end

  def test_opt_in_and_unsupported_characteristics
    schema = P::SchemaDefinition.define(id: EXT, name: "Unsafe") { |s| s.attribute("secret", mutability: "writeOnly") }
    assert_raises(ArgumentError) { build([schema]) }
    assert_raises(ArgumentError) { build([@schema, @schema]) }
    @app = build([])
    request("GET", "/Schemas/#{EXT}", expected: 404)
    request("POST", "/Users", expected: 400, body: { "schemas" => [USER, EXT], "userName" => "No", EXT => { level: 1 } })
  end
end
