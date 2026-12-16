# frozen_string_literal: true

require_relative "../batch3/acceptance_test"

ActiveRecord::Base.connection_pool.with_connection do |db|
  db.add_column :scim_users, :scim_enterprise, :json, null: false, default: {}
  db.add_column :scim_users, :scim_manager_id, :string
  db.add_foreign_key :scim_users, :scim_users, column: %i[tenant_key directory_key scim_manager_id],
    primary_key: %i[tenant_key directory_key scim_id]
  db.add_column :scim_users, :cascading_manager_id, :string
  db.add_foreign_key :scim_users, :scim_users, column: %i[tenant_key directory_key cascading_manager_id],
    primary_key: %i[tenant_key directory_key scim_id], on_delete: :cascade
end
CRMable::User.reset_column_information

class Batch5EnterpriseTest < Minitest::Test
  include Batch3Lab
  ENT = Scimable::Protocol::EnterpriseUserAttributes::URN

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
    @errors = []
    @app = config.build(mount_path: ROOT)
  end

  def config(enterprise: :scim_enterprise, manager_id: :scim_manager_id)
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize: ->(**) { true },
      authorize_discovery: ->(**) { true }, directory: CRMable::Directory,
      membership: CRMable::Membership, on_error: ->(error, _) { @errors << error }) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active,
        enterprise: enterprise, manager_id: manager_id
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
    end
  end

  def request(method, path, token: "a", body: nil, expected: 200)
    result = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, result.status, "#{result.body} #{@errors.map { |e| e.full_message(highlight: false).lines.first(3).join }.join}"
    JSON.parse(result.body) unless result.body.empty?
  end

  def user(name, token: "a", attributes: nil, expected: 201)
    body = { "schemas" => [USER], "userName" => name, "active" => true }
    if attributes
      body["schemas"] << ENT
      body[ENT] = attributes
    end
    request("POST", "/Users", token: token, body: body, expected: expected)
  end

  def patch(id, *operations, expected: 200)
    request("PATCH", "/Users/#{id}", body: { schemas: [PATCH], Operations: operations }, expected: expected)
  end

  def test_enterprise_roundtrip_discovery_patch_and_put
    manager = user("Manager").fetch("id")
    u = user("Employee", attributes: { department: "Engineering", employeeNumber: "7",
      manager: { value: manager } })
    id = u.fetch("id")
    assert_includes u.fetch("schemas"), ENT
    assert_equal "#{ROOT}/Users/#{manager}", u.dig(ENT, "manager", "$ref")
    assert_equal "7", u.dig(ENT, "employeeNumber")
    assert_equal u, request("GET", "/Users/#{id}")
    stored = CRMable::User.find_by!(scim_id: id)
    assert_equal({ "department" => "Engineering", "employeeNumber" => "7" }, stored.scim_enterprise)
    assert_equal manager, stored.scim_manager_id
    schema = request("GET", "/Schemas/#{ENT}")
    assert_equal ENT, schema.fetch("id")
    types = request("GET", "/ResourceTypes")
    assert_includes types.fetch("Resources").find { |r| r["id"] == "User" }.fetch("schemaExtensions"), { "schema" => ENT, "required" => false }
    changed = patch(id, { op: "replace", path: "#{ENT}:department", value: "Finance" })
    assert_equal "Finance", changed.dig(ENT, "department")
    assert_equal manager, changed.dig(ENT, "manager", "value")
    request("PUT", "/Users/#{id}", body: { schemas: [USER], userName: "Employee", active: true })
    refute request("GET", "/Users/#{id}").key?(ENT)
    assert_nil stored.reload.scim_manager_id
    assert_equal({}, stored.scim_enterprise)
  end

  def test_reference_scope_rollback_and_restrict_manager_delete
    manager = user("Manager").fetch("id")
    foreign_ids = %w[b c].map { |token| user("Foreign manager", token: token).fetch("id") }
    id = user("Employee", attributes: { department: "Old", manager: { value: manager } }).fetch("id")
    (foreign_ids + [SecureRandom.uuid]).each do |foreign|
      before = CRMable::User.count
      user("Rejected", attributes: { manager: { value: foreign } }, expected: 400)
      assert_equal before, CRMable::User.count
      patch(id, { op: "replace", path: "#{ENT}:department", value: "New" },
        { op: "replace", path: "#{ENT}:manager.value", value: foreign }, expected: 400)
      assert_equal "Old", request("GET", "/Users/#{id}").dig(ENT, "department")
      assert_equal manager, request("GET", "/Users/#{id}").dig(ENT, "manager", "value")
    end
    patch(id, { op: "replace", path: "#{ENT}:manager.value", value: id }, expected: 400)
    request("DELETE", "/Users/#{manager}", expected: 400)
    assert_equal manager, request("GET", "/Users/#{manager}").fetch("id")
    patch(id, { op: "remove", path: "#{ENT}:manager" })
    request("DELETE", "/Users/#{manager}", expected: 204)
    assert_nil request("GET", "/Users/#{id}").dig(ENT, "manager")
  end

  def test_mapping_opt_in_and_validation
    assert_raises(ArgumentError) { config(manager_id: nil) }
    assert_raises(ArgumentError) { config(manager_id: :missing).build(mount_path: ROOT) }
    assert_raises(ArgumentError) { config(manager_id: :cascading_manager_id).build(mount_path: ROOT) }
    assert_raises(ArgumentError) { config(enterprise: :user_name).build(mount_path: ROOT) }
    @app = config(enterprise: nil, manager_id: nil).build(mount_path: ROOT)
    user("Not enabled", attributes: { department: "Denied" }, expected: 400)
    request("GET", "/Schemas/#{ENT}", expected: 404)
  end
end
