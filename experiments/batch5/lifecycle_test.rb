# frozen_string_literal: true

require_relative "../batch3/acceptance_test"

ActiveRecord::Base.connection_pool.with_connection do |db|
  %i[scim_users scim_groups].each do |table|
    db.add_column table, :scim_created_at, :datetime, null: false
    db.add_column table, :scim_modified_at, :datetime, null: false
  end
  db.add_column :scim_users, :scim_profile, :json, null: false, default: {}
  db.create_table :scim_lifecycle_events do |t|
    t.string :resource_id, null: false
    t.string :resource_type, null: false
    t.string :operation, null: false
    t.string :tenant_key, null: false
    t.string :directory_key, null: false
  end
end
[CRMable::User, CRMable::Group].each(&:reset_column_information)

class LifecycleEvent < ActiveRecord::Base
  self.table_name = "scim_lifecycle_events"
end
Minitest.after_run { ActiveRecord::Base.connection_pool.with_connection { |db| db.drop_table :scim_lifecycle_events } }

# Batch3 also creates records through its own unconfigured mount. Its fixtures
# need database defaults for the new optional timestamp columns.
ActiveRecord::Base.connection_pool.with_connection do |db|
  %i[scim_users scim_groups].each do |table|
    %i[scim_created_at scim_modified_at].each do |column|
      db.change_column_default table, column, Time.utc(2000, 1, 1)
    end
  end
end
[CRMable::User, CRMable::Group].each(&:reset_column_information)

class Batch5LifecycleTest < Minitest::Test
  include Batch3Lab

  def setup
    LifecycleEvent.delete_all
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
    @deny = false
    @map_invalid = false
    @app = config.build(mount_path: ROOT)
  end

  def config(created: :scim_created_at, modified: :scim_modified_at)
    hook = ->(scope:, resource_type:, operation:, resource_id:) {
      LifecycleEvent.create!(resource_id: resource_id, resource_type: resource_type.to_s, operation: operation.to_s,
        tenant_key: scope.tenant_key, directory_key: scope.directory_key)
      !@deny
    }
    Scimable::RailsIntegration.configure(authentication: AUTH, authorize_discovery: ->(**) { true },
      authorize: ->(principal:, operation:, **) { principal.actor_ref != "read-only" || %i[list fetch].include?(operation) },
      directory: CRMable::Directory, membership: CRMable::Membership) do |c|
      c.resource :users, model: CRMable::User, label: :user_name, folded_label: :name_key, active: :active, profile: :scim_profile
      c.resource :groups, model: CRMable::Group, label: :display_name, folded_label: :name_key
      c.lifecycle :users, created: created, modified: modified, after_write: hook,
        map_write: ->(operation:, profile:, **) {
          if @map_invalid
            profile.merge("active" => false)
          elsif operation == :create
            profile.merge("title" => "Host verified")
          else
            profile
          end
        }
      c.lifecycle :groups, created: :scim_created_at, modified: :scim_modified_at, after_write: hook
    end
  end

  def request(method, path, token: "a", body: nil, expected: 200)
    response = Rack::MockRequest.new(->(env) { @app.call(env.merge("SCRIPT_NAME" => ROOT)) }).request(method, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
    assert_equal expected, response.status, response.body
    JSON.parse(response.body) unless response.body.empty?
  end

  def create_user(name = "Ada", token: "a", expected: 201)
    request("POST", "/Users", token: token, expected: expected,
      body: { schemas: [USER], userName: name, title: "Input" })
  end

  def patch(path, *ops, token: "a", expected: 200)
    request("PATCH", path, token: token, expected: expected, body: { schemas: [PATCH], Operations: ops })
  end

  def test_user_mapping_timestamps_and_hook_order
    user = create_user
    id = user.fetch("id")
    path = "/Users/#{id}"
    assert_equal "Host verified", user.fetch("title")
    assert_equal user.dig("meta", "created"), user.dig("meta", "lastModified")
    assert_equal ["create"], LifecycleEvent.pluck(:operation)
    assert_equal id, LifecycleEvent.sole.resource_id
    assert_equal SCOPE.tenant_key, LifecycleEvent.sole.tenant_key
    assert_equal user, request("GET", path)
    assert_equal 1, LifecycleEvent.count
    record = CRMable::User.find_by!(scim_id: id)
    record.update_columns(scim_created_at: Time.utc(2000, 1, 1), scim_modified_at: Time.utc(2000, 1, 1))
    before = request("GET", path)
    after = patch(path, { op: "replace", path: "title", value: "Changed" })
    assert_equal before.dig("meta", "created"), after.dig("meta", "created")
    assert_operator after.dig("meta", "lastModified"), :>, before.dig("meta", "lastModified")
    noop = patch(path, { op: "replace", path: "title", value: "Changed" })
    assert_equal after.dig("meta", "lastModified"), noop.dig("meta", "lastModified")
    error = patch(path, { op: "replace", path: "meta.created", value: "2001-01-01T00:00:00Z" }, expected: 400)
    assert_equal "mutability", error.fetch("scimType")
    request("DELETE", path, expected: 204)
    assert_equal %w[create patch patch remove], LifecycleEvent.order(:id).pluck(:operation)
  end

  def test_failure_rolls_back_hook_and_resource
    user = create_user
    path = "/Users/#{user.fetch("id")}"
    @deny = true
    patch(path, { op: "replace", path: "title", value: "Rejected" }, expected: 500)
    assert_equal user, request("GET", path)
    request("DELETE", path, expected: 500)
    assert_equal user, request("GET", path)
    create_user("Rejected", expected: 500)
    assert_equal 1, CRMable::User.count
    assert_equal 1, LifecycleEvent.count
    @deny = false
    @map_invalid = true
    create_user("Invalid map", expected: 400)
    assert_equal 1, CRMable::User.count
    assert_equal 1, LifecycleEvent.count
    @map_invalid = false
    create_user("Denied", token: "read-only", expected: 403)
    patch(path, { op: "replace", path: "title", value: "Foreign" }, token: "b", expected: 404)
    assert_equal 1, LifecycleEvent.count
  end

  def test_group_membership_timestamp_and_mapping_validation
    user = create_user
    group = request("POST", "/Groups", expected: 201, body: { schemas: [GROUP], displayName: "Team" })
    id = group.fetch("id")
    record = CRMable::Group.find_by!(scim_id: id)
    record.update_columns(scim_created_at: Time.utc(2000, 1, 1), scim_modified_at: Time.utc(2000, 1, 1))
    path = "/Groups/#{id}"
    before = request("GET", path)
    after = patch(path, { op: "add", path: "members", value: [{ value: user.fetch("id") }] })
    assert_operator after.dig("meta", "lastModified"), :>, before.dig("meta", "lastModified")
    assert_equal before.dig("meta", "created"), after.dig("meta", "created")
    assert_equal "groups", LifecycleEvent.order(:id).last.resource_type
    assert_raises(ArgumentError) { config(created: :user_name).build(mount_path: ROOT) }
    assert_raises(ArgumentError) { config(modified: :missing).build(mount_path: ROOT) }
  end
end
