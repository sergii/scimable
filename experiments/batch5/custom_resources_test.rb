# frozen_string_literal: true

require_relative "../batch3/acceptance_test"

class CustomDevice < ActiveRecord::Base
  self.table_name = "scim_devices"
end

ActiveRecord::Base.connection_pool.with_connection do |db|
  db.create_table :scim_devices do |t|
    t.string :tenant_key, null: false
    t.string :directory_key, null: false
    t.string :scim_id, null: false
    t.json :scim_document, null: false, default: {}
    t.datetime :scim_created_at, null: false
    t.datetime :scim_modified_at, null: false
  end
  db.add_index :scim_devices, %i[tenant_key directory_key scim_id], unique: true
  db.add_foreign_key :scim_devices, :scim_directories, column: %i[tenant_key directory_key], primary_key: %i[tenant_key directory_key]
end
Minitest.after_run { ActiveRecord::Base.connection_pool.with_connection { |db| db.drop_table :scim_devices } }

class Batch5CustomResourcesTest < Minitest::Test
  include Batch3Lab
  P = Scimable::Protocol
  DEVICE = "urn:example:scim:schemas:core:2.0:Device"

  def setup
    CustomDevice.delete_all
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
    @schema = P::SchemaDefinition.define(id: DEVICE, name: "Device") do |s|
      s.attribute("displayName", required: true)
      s.attribute("enabled", type: "boolean")
      s.attribute("caseExactString", case_exact: true)
      s.attribute("ports", type: "complex", multi_valued: true) do |p|
        p.attribute("type")
        p.attribute("number", type: "integer")
      end
    end
    @app = config.build(mount_path: ROOT)
  end

  def teardown
    CustomDevice.delete_all
  end

  def config(limit: 10, endpoint: "/Devices", model: CustomDevice)
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize_discovery: ->(**) { true },
      authorize: ->(resource_type:, principal:, operation:, **) {
        resource_type != "Device" || principal.actor_ref != "read-only" || %i[list fetch].include?(operation)
      }, directory: CRMable::Directory, membership: CRMable::Membership) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
      c.custom_resource "Device", endpoint: endpoint, schema: @schema, model: model, document_filter_limit: limit
      c.lifecycle "Device", created: :scim_created_at, modified: :scim_modified_at
    end
  end

  def request(method, path, token: "a", body: nil, expected: 200)
    response = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def create(name = "Laptop", token: "a")
    request("POST", "/Devices", token: token, expected: 201,
      body: { schemas: [DEVICE], displayName: name, enabled: false,
        ports: [{ type: "usb", number: 2 }, { type: "hdmi", number: 1 }] })
  end

  def patch(path, *operations, token: "a", expected: 200)
    request("PATCH", path, token: token, expected: expected, body: { schemas: [PATCH], Operations: operations })
  end

  def test_discovery_lifecycle_and_scope
    doc = create
    path = "/Devices/#{doc.fetch("id")}"
    assert_equal ROOT + path, doc.dig("meta", "location")
    assert_equal "Device", doc.dig("meta", "resourceType")
    assert_equal doc.dig("meta", "created"), doc.dig("meta", "lastModified")
    assert_kind_of String, doc.dig("meta", "created")
    assert_equal "/Devices", request("GET", "/ResourceTypes/Device").fetch("endpoint")
    assert_equal DEVICE, request("GET", "/Schemas/#{DEVICE}").fetch("id")
    assert_equal doc, request("GET", path)
    %w[b c].each do |token|
      request("GET", path, token: token, expected: 404)
      patch(path, { op: "replace", path: "displayName", value: "Foreign" }, token: token, expected: 404)
      request("DELETE", path, token: token, expected: 404)
    end
    request("POST", "/Devices", token: "read-only", expected: 403, body: { schemas: [DEVICE], displayName: "Denied" })
    request("GET", "/Devices", token: "invalid", expected: 401)
    changed = patch(path, { op: "replace", path: "ports[type eq \"usb\"].number", value: 4 },
      { op: "replace", path: "displayName", value: "Desktop" })
    assert_equal 4, changed.fetch("ports").first.fetch("number")
    assert_equal doc.dig("meta", "created"), changed.dig("meta", "created")
    assert_operator changed.dig("meta", "lastModified"), :>=, doc.dig("meta", "lastModified")
    error = patch(path, { op: "replace", path: "enabled", value: true }, { op: "remove", path: "displayName" }, expected: 400)
    assert_equal "mutability", error.fetch("scimType")
    assert_equal changed, request("GET", path)
    replaced = request("PUT", path, body: { schemas: [DEVICE], displayName: "Phone" })
    assert_equal "Phone", replaced.fetch("displayName")
    refute replaced.key?("enabled")
    assert_equal({ "displayName" => "Phone" }, CustomDevice.find_by!(scim_id: doc.fetch("id")).scim_document)
    request("DELETE", path, expected: 204)
    request("GET", path, expected: 404)
  end

  def test_filters_pagination_projection_and_root_search
    first = create
    second = create("Desktop")
    create("Foreign", token: "b")
    query = URI.encode_www_form(filter: 'ports[type eq "usb" and number eq 2] and enabled eq false', count: 1)
    page = request("GET", "/Devices?#{query}")
    assert_equal 2, page.fetch("totalResults")
    assert_equal [first.fetch("id"), second.fetch("id")].sort.first, page.fetch("Resources").first.fetch("id")
    projected = request("GET", "/Devices/#{first.fetch("id")}?attributes=enabled")
    assert_equal %w[enabled id schemas], projected.keys.sort
    search = request("POST", "/.search", body: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], filter: 'meta.resourceType eq "Device"' })
    assert_equal 2, search.fetch("totalResults")
    assert search.fetch("Resources").all? { |row| row.dig("meta", "resourceType") == "Device" }
    root = request("GET", "/?filter=id%20pr")
    assert_equal 2, root.fetch("totalResults")
    assert_equal [first.fetch("id"), second.fetch("id")].sort, root.fetch("Resources").map { |r| r.fetch("id") }.sort
    assert_equal 1, request("GET", "/?filter=id%20pr", token: "b").fetch("totalResults")
    @app = config(limit: 1).build(mount_path: ROOT)
    error = request("GET", "/Devices?#{query}", expected: 400)
    assert_equal "tooMany", error.fetch("scimType")
    assert_equal 2, request("GET", "/Devices").fetch("totalResults")
  end

  def test_case_exact_custom_attribute_and_scope
    local = request("POST", "/Devices", expected: 201,
      body: { schemas: [DEVICE], displayName: "Local", caseExactString: "CaSeExAcT" })
    request("POST", "/Devices", token: "b", expected: 201,
      body: { schemas: [DEVICE], displayName: "Foreign", caseExactString: "caseexact" })
    wrong = request("GET", "/Devices?#{URI.encode_www_form(filter: 'caseExactString eq "caseexact"')}")
    assert_equal 0, wrong.fetch("totalResults")
    assert_empty wrong.fetch("Resources")
    correct = request("GET", "/Devices?#{URI.encode_www_form(filter: 'caseExactString eq "CaSeExAcT"')}")
    assert_equal 1, correct.fetch("totalResults")
    assert_equal [local.fetch("id")], correct.fetch("Resources").map { |row| row.fetch("id") }
    schema = request("GET", "/Schemas/#{DEVICE}")
    assert_equal true, schema.fetch("attributes").find { |a| a.fetch("name") == "caseExactString" }.fetch("caseExact")
  end

  def test_rejects_invalid_mapping_and_documents
    assert_raises(ArgumentError) { config(endpoint: "/Users") }
    assert_raises(ArgumentError) { config(model: CRMable::User).build(mount_path: ROOT) }
    assert_raises(ArgumentError) { config(limit: 501) }
    [
      { schemas: [DEVICE] },
      { schemas: [DEVICE], displayName: "x", enabled: "true" },
      { schemas: [DEVICE], displayName: "x", unknown: "x" },
      { schemas: [DEVICE], displayName: "x", id: "client" },
      { schemas: [USER], displayName: "x" }
    ].each { |body| request("POST", "/Devices", body: body, expected: 400) }
    assert_equal 0, CustomDevice.count
  end
end
