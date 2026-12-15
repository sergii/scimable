# frozen_string_literal: true

require_relative "embedded_mode_test"

class OptionalActiveTest < Minitest::Test
  include Batch3Lab
  E = EmbeddedLab
  RI = Scimable::RailsIntegration

  def setup
    E::MODELS.each(&:delete_all)
    MODELS.each(&:delete_all)
    SCOPES.each_value { |scope| CRMable::Directory.create!(tenant_key: scope.tenant_key, directory_key: scope.directory_key) }
    @deny = false
    @guard_calls = []
  end

  def config(mode, optional: true, guard: true)
    policy = guard ? ->(scope:, operation:) { @guard_calls << [scope.directory_key, operation]; !@deny } : nil
    RI.configure(integration_mode: mode, allow_unassigned_active: optional,
      authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
      directory: CRMable::Directory, membership: mode == :embedded ? E::Membership : CRMable::Membership,
      deprovision_guard: policy) do |c|
      if mode == :dedicated
        c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active
        c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
      else
        c.embedded_resource E::Assignment
        c.embedded_resource E.group_mapping
      end
    end
  end

  def request(app, verb, path, expected:, body: nil, token: "a")
    response = Rack::MockRequest.new(->(env) { app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(verb, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def patch(app, path, expected, *operations)
    request(app, "PATCH", path, expected: expected, body: { schemas: [PATCH], Operations: operations })
  end

  def filter(app, expr)
    request(app, "GET", "/Users?#{URI.encode_www_form(filter: expr)}", expected: 200).fetch("Resources").map { |u| u.fetch("id") }
  end

  def with_nullable(mode)
    model, column = mode == :dedicated ? [CRMable::User, :active] : [E::Assignment, :enabled]
    table = model.table_name
    db = model.connection
    db.change_column_default(table, column, nil)
    db.change_column_null(table, column, true)
    model.reset_column_information
    yield model, column
  ensure
    E::MODELS.each(&:delete_all)
    MODELS.take(3).each(&:delete_all)
    db.change_column_null(table, column, false)
    db.change_column_default(table, column, mode == :dedicated ? true : nil)
    model.reset_column_information
  end

  def test_opt_in_requires_nullable_without_default_and_guard
    assert_raises(ArgumentError) { config(:dedicated, guard: false) }
    %i[dedicated embedded].each do |mode|
      assert_raises(ArgumentError) { config(mode).build(mount_path: ROOT) }
      with_nullable(mode) do
        assert_raises(ArgumentError) { config(mode, optional: false).build(mount_path: ROOT) }
        assert config(mode).build(mount_path: ROOT)
      end
    end
  end

  def test_unassignment_roundtrip_and_scope_in_both_modes
    %i[dedicated embedded].each do |mode|
      with_nullable(mode) do |model, column|
        @deny = false
        @guard_calls.clear
        app = config(mode).build(mount_path: ROOT)
        make = ->(name, token: "a", **attrs) {
          request(app, "POST", "/Users", token: token, expected: 201, body: { schemas: [USER], userName: name }.merge(attrs))
        }
        u = make.call("Assigned", active: true)
        v = make.call("Unassigned")
        w = make.call("Disabled", active: false)
        foreign = make.call("Foreign", token: "b", active: true)
        id = u.fetch("id")
        path = "/Users/#{id}"
        refute v.key?("active")
        assert_equal [id], filter(app, "active eq true")
        assert_equal [w.fetch("id")], filter(app, "active eq false")
        assert_equal [id, w.fetch("id")].sort, filter(app, "active pr").sort
        assert_equal [v.fetch("id")], filter(app, "active eq null")
        request(app, "GET", "/Users/#{foreign.fetch('id')}", expected: 404)
        @deny = true
        patch(app, path, 403, { op: "remove", path: "active" })
        assert_equal true, request(app, "GET", path, expected: 200).fetch("active")
        @deny = false
        refute patch(app, path, 200, { op: "remove", path: "active" }).key?("active")
        row = model.find_by!(mode == :dedicated ? { scim_id: id } : { provisioning_id: id })
        assert_nil row.public_send(column)
        # Reference authorization witness: nil and false never satisfy an active grant.
        refute row.public_send(column).equal?(true)
        assert_empty filter(app, "active eq true")
        refute request(app, "PUT", path, expected: 200, body: { schemas: [USER], userName: "Renamed" }).key?("active")
        assert_equal "mutability", patch(app, path, 400, { op: "replace", path: "active", value: true },
          { op: "remove", path: "userName" }).fetch("scimType")
        refute request(app, "GET", path, expected: 200).key?("active")
        assert_equal true, patch(app, path, 200, { op: "replace", path: "active", value: true }).fetch("active")
        refute request(app, "PUT", path, expected: 200, body: { schemas: [USER], userName: "Renamed", active: nil }).key?("active")
        assert_equal 3, @guard_calls.count { |_, op| op == :deactivate }
      end
    end
  end
end
