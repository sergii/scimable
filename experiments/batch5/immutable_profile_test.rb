# frozen_string_literal: true

require_relative "embedded_mode_test"

ActiveRecord::Base.connection_pool.with_connection do |db|
  db.add_column :scim_users, :scim_profile, :json, null: false, default: {}
end
CRMable::User.reset_column_information

class ImmutableProfileTest < Minitest::Test
  include Batch3Lab
  E = EmbeddedLab
  RI = Scimable::RailsIntegration

  def setup
    E::MODELS.each(&:delete_all)
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
  end

  def teardown
    E::MODELS.each(&:delete_all)
  end

  def config(mode, fields: ["title"], hook: nil)
    RI.configure(integration_mode: mode, immutable_profile_attributes: fields,
      authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: mode == :embedded ? E::Membership : CRMable::Membership,
      deprovision_guard: ->(**) { true }) do |c|
      if mode == :dedicated
        c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active, profile: :scim_profile
        c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
      else
        c.embedded_resource E::Assignment
        c.embedded_resource E.group_mapping
      end
      c.lifecycle :users, map_write: hook if hook
    end
  end

  def request(app, verb, path, expected:, body: nil, token: "a")
    response = Rack::MockRequest.new(->(env) { app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(verb, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def patch(app, path, expected, *ops)
    request(app, "PATCH", path, expected: expected, body: { schemas: [PATCH], Operations: ops })
  end

  def test_immutable_scalar_contract_on_both_modes
    %i[dedicated embedded].each do |mode|
      app = config(mode).build(mount_path: ROOT)
      schema = request(app, "GET", "/Schemas", expected: 200).fetch("Resources").find { |row| row.fetch("id") == USER }
      assert_equal "immutable", schema.fetch("attributes").find { |a| a.fetch("name") == "title" }.fetch("mutability")
      u = request(app, "POST", "/Users", expected: 201, body: { schemas: [USER], userName: "Ada" })
      path = "/Users/#{u.fetch('id')}"
      refute u.key?("title")
      assert_equal "First", patch(app, path, 200, { op: "add", path: "title", value: "First" }).fetch("title")
      assert_equal "First", patch(app, path, 200, { op: "replace", path: "title", value: "First" }).fetch("title")
      assert_equal "mutability", patch(app, path, 400, { op: "replace", path: "title", value: "Other" }).fetch("scimType")
      assert_equal "mutability", patch(app, path, 400, { op: "remove", path: "title" }).fetch("scimType")
      patch(app, path, 400, { op: "replace", path: "active", value: false }, { op: "replace", path: "title", value: "Other" })
      assert_equal true, request(app, "GET", path, expected: 200).fetch("active")
      assert_equal "First", request(app, "PUT", path, expected: 200, body: { schemas: [USER], userName: "Ada" }).fetch("title")
      assert_equal "First", request(app, "PUT", path, expected: 200, body: { schemas: [USER], userName: "Ada", title: "First" }).fetch("title")
      assert_equal "mutability", request(app, "PUT", path, expected: 400, body: { schemas: [USER], userName: "Ada", title: "Other" }).fetch("scimType")
      assert_equal "mutability", request(app, "PUT", path, expected: 400, body: { schemas: [USER], userName: "Ada", title: nil }).fetch("scimType")
      request(app, "GET", path, expected: 404, token: "b")
      assert_equal "First", request(app, "GET", path, expected: 200).fetch("title")
      mutable = config(mode, fields: []).build(mount_path: ROOT)
      assert_equal "Mutable", patch(mutable, path, 200, { op: "replace", path: "title", value: "Mutable" }).fetch("title")
    end
  end

  def test_mutation_planning_preserves_hook_order_and_rollback
    %i[dedicated embedded].each do |mode|
      calls = []
      reject = false
      hook = ->(scope:, operation:, resource_id:, profile:) {
        calls << [scope.tenant_key, scope.directory_key, operation, resource_id,
          profile["title"], ActiveRecord::Base.connection_pool.with_connection { |db| db.transaction_open? }]
        reject ? profile.merge("title" => "Rejected") : profile
      }
      app = config(mode, hook: hook).build(mount_path: ROOT)
      u = request(app, "POST", "/Users", expected: 201,
        body: { schemas: [USER], userName: "Planned", title: "First" })
      id = u.fetch("id")
      path = "/Users/#{id}"
      assert_equal [[SCOPE.tenant_key, SCOPE.directory_key, :create, id, "First", true]], calls, mode
      calls.clear
      replaced = request(app, "PUT", path, expected: 200,
        body: { schemas: [USER], userName: "Renamed" })
      assert_equal "First", replaced.fetch("title"), mode
      assert_equal [[SCOPE.tenant_key, SCOPE.directory_key, :replace, id, "First", true]], calls, mode
      calls.clear
      assert_equal "mutability", patch(app, path, 400,
        { op: "replace", path: "title", value: "Other" }).fetch("scimType")
      assert_empty calls
      reject = true
      assert_equal "mutability", patch(app, path, 400,
        { op: "replace", path: "active", value: false }).fetch("scimType")
      assert_equal [[SCOPE.tenant_key, SCOPE.directory_key, :patch, id, "First", true]], calls, mode
      assert_equal replaced, request(app, "GET", path, expected: 200), mode
    end
  end

  def test_invalid_configuration_and_hook_cannot_change_assigned_value
    assert_raises(ArgumentError) { config(:dedicated, fields: ["active"]) }
    assert_raises(ArgumentError) { config(:embedded, fields: ["locale"]).build(mount_path: ROOT) }
    %i[dedicated embedded].each do |mode|
      app = config(mode, hook: ->(operation:, profile:, **) { operation == :create ? profile : profile.merge("title" => "Hook") }).build(mount_path: ROOT)
      u = request(app, "POST", "/Users", expected: 201, body: { schemas: [USER], userName: "Ada", title: "First" })
      path = "/Users/#{u.fetch('id')}"
      assert_equal "mutability", patch(app, path, 400, { op: "replace", path: "active", value: false }).fetch("scimType")
      assert_equal true, request(app, "GET", path, expected: 200).fetch("active")
      assert_equal "First", request(app, "GET", path, expected: 200).fetch("title")
    end
  end
end
