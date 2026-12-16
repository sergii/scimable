# frozen_string_literal: true

require_relative "embedded_mode_test"
require "timeout"
require "thread"

class SharedModesTest < Minitest::Test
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

  def config(mode, **options)
    shared = { authentication: AUTH, authorize: ->(principal:, operation:, **) {
      principal.actor_ref != "read-only" || %i[list fetch].include?(operation)
    }, authorize_discovery: ->(principal:) { principal.actor_ref != "read-only" },
      directory: CRMable::Directory, deprovision_guard: ->(**) { true } }.merge(options)
    if mode == :dedicated
      RI.dedicated(**shared, membership: CRMable::Membership, users: CRMable::User, groups: CRMable::Group)
    else
      RI.configure(**shared, integration_mode: :embedded, membership: E::Membership) do |c|
        c.embedded_resource E::Assignment
        c.embedded_resource E.group_mapping
      end
    end
  end

  def request(app, verb, path, body: nil, token: "a", root: ROOT)
    Rack::MockRequest.new(->(env) { app.call(env.merge("SCRIPT_NAME" => root)) }).request(verb, path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "")
  end

  def create(app, name, token: "a")
    request(app, "POST", "/Users", token: token, body: { schemas: [USER], userName: name, active: true })
  end

  def patch(app, path, *ops, token: "a")
    request(app, "PATCH", path, token: token, body: { schemas: [PATCH], Operations: ops })
  end

  def test_same_security_and_atomic_write_contract
    %i[dedicated embedded].each do |mode|
      reject = false
      c = config(mode, mutation_journal: ->(**) { !reject })
      app = c.build(mount_path: ROOT)
      assert_equal 401, request(app, "GET", "/Users", token: "invalid").status, mode
      assert_equal 403, request(app, "GET", "/Schemas", token: "read-only").status, mode
      assert_equal 403, create(app, "Denied", token: "read-only").status, mode
      u = create(app, "same")
      foreign = %w[b c].map { |token| create(app, "same", token: token) }
      assert_equal [201, 201, 201], [u, *foreign].map(&:status), mode
      id = JSON.parse(u.body).fetch("id")
      others = foreign.map { |res| JSON.parse(res.body).fetch("id") }
      assert_raises(NameError) { Scimable::RailsIntegration::StorageReferences }
      assert_raises(NameError) { Scimable::RailsIntegration::StorageMutationPlanning }
      assert_raises(NameError) { Scimable::RailsIntegration::StorageWrites }
      %i[scoped_reference_exists? validate_manager_reference! member_resolver plan_mutation map_user_profile user_change group_change write write_attributes sync_members].each do |method|
        assert_includes c.storage.private_methods, method
        refute_respond_to c.storage, method
      end
      path = "/Users/#{id}"
      assert_equal 409, create(app, "SAME").status, mode
      %w[b c].each do |token|
        assert_equal 404, request(app, "GET", path, token: token).status, mode
        assert_equal 404, patch(app, path, { op: "replace", path: "active", value: false }, token: token).status, mode
        assert_equal 404, request(app, "DELETE", path, token: token).status, mode
      end
      group = request(app, "POST", "/Groups", body: { schemas: [GROUP], displayName: "Team", members: [{ value: id }] })
      assert_equal 201, group.status, mode
      gp = "/Groups/#{JSON.parse(group.body).fetch("id")}"
      (others + [SecureRandom.uuid]).each do |other|
        assert_equal 400, request(app, "POST", "/Groups",
          body: { schemas: [GROUP], displayName: "Rejected", members: [{ value: other }] }).status, mode
        assert_equal 400, patch(app, gp, { op: "replace", path: "displayName", value: "Wrong" },
          { op: "add", path: "members", value: [{ value: other }] }).status, mode
        unchanged = JSON.parse(request(app, "GET", gp).body)
        assert_equal "Team", unchanged.fetch("displayName"), mode
        assert_equal [id], unchanged.fetch("members").map { |m| m.fetch("value") }, mode
      end
      reject = true
      assert_equal 500, patch(app, path, { op: "replace", path: "active", value: false }).status, mode
      assert_equal 500, request(app, "DELETE", path).status, mode
      assert_equal true, JSON.parse(request(app, "GET", path).body).fetch("active"), mode
      assert_equal [id], JSON.parse(request(app, "GET", gp).body).fetch("members").map { |m| m.fetch("value") }, mode
      reject = false
      assert_equal 204, request(app, "DELETE", path).status, mode
      assert_empty JSON.parse(request(app, "GET", gp).body).fetch("members"), mode
    end
  end

  def test_write_seam_preserves_guard_and_group_journal_rollback
    %i[dedicated embedded].each do |mode|
      deny = false
      reject = false
      guard_calls = []
      c = config(mode, deprovision_guard: ->(scope:, operation:) {
        guard_calls << [scope.tenant_key, scope.directory_key, operation,
          ActiveRecord::Base.connection_pool.with_connection { |db| db.transaction_open? }]
        !deny
      }, mutation_journal: ->(**) { !reject })
      app = c.build(mount_path: ROOT)
      a, b = %w[First Second].map do |name|
        response = create(app, name)
        assert_equal 201, response.status, mode
        JSON.parse(response.body)
      end
      aid, bid = [a, b].map { |u| u.fetch("id") }
      user_path = "/Users/#{aid}"
      group = request(app, "POST", "/Groups",
        body: { schemas: [GROUP], displayName: "Before", members: [{ value: aid }] })
      assert_equal 201, group.status, mode
      original = JSON.parse(group.body)
      group_path = "/Groups/#{original.fetch('id')}"
      deny = true
      assert_equal 403, patch(app, user_path,
        { op: "replace", path: "userName", value: "Denied" },
        { op: "replace", path: "active", value: false }).status, mode
      assert_equal [[SCOPE.tenant_key, SCOPE.directory_key, :deactivate, true]], guard_calls, mode
      before_user = JSON.parse(request(app, "GET", user_path).body)
      assert_equal "First", before_user.fetch("userName"), mode
      assert_equal true, before_user.fetch("active"), mode
      deny = false
      reject = true
      ops = [{ op: "replace", path: "displayName", value: "After" },
        { op: "replace", path: "members", value: [{ value: bid }] }]
      assert_equal 500, patch(app, group_path, *ops).status, mode
      assert_equal original, JSON.parse(request(app, "GET", group_path).body), mode
      assert_equal 500, request(app, "DELETE", group_path).status, mode
      assert_equal original, JSON.parse(request(app, "GET", group_path).body), mode
      reject = false
      changed = patch(app, group_path, *ops)
      assert_equal 200, changed.status, mode
      updated = JSON.parse(changed.body)
      assert_equal "After", updated.fetch("displayName"), mode
      assert_equal [bid], updated.fetch("members").map { |m| m.fetch("value") }, mode
      assert_equal updated, JSON.parse(request(app, "GET", group_path).body), mode
      assert_equal 204, request(app, "DELETE", group_path).status, mode
      assert_equal 404, request(app, "GET", group_path).status, mode
    end
  end

  def race(*actions)
    ready, gate = Queue.new, Queue.new
    threads = actions.map do |action|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          gate.pop
          action.call.status
        end
      end
    end
    Timeout.timeout(30) do
      actions.size.times { ready.pop }
      actions.size.times { gate << true }
      threads.map(&:value)
    end
  ensure
    threads&.each { |thread| thread.kill if thread.alive? }
    threads&.each(&:join)
  end

  def test_concurrent_scoped_duplicate_and_membership_add
    %i[dedicated embedded].each do |mode|
      app = config(mode).build(mount_path: ROOT)
      3.times do |i|
        name = "race-#{i}"
        assert_equal [201, 409], race(-> { create(app, name) }, -> { create(app, name.upcase) }).sort, mode
        assert_equal [201, 201], race(-> { create(app, "foreign-#{i}", token: "b") },
          -> { create(app, "foreign-#{i}", token: "c") }).sort, mode
      end
      user = create(app, "member")
      id = JSON.parse(user.body).fetch("id")
      group = request(app, "POST", "/Groups", body: { schemas: [GROUP], displayName: "Race" })
      path = "/Groups/#{JSON.parse(group.body).fetch("id")}"
      add = -> { patch(app, path, { op: "add", path: "members", value: [{ value: id }] }) }
      assert_equal [200, 200], race(add, add).sort, mode
      assert_equal [id], JSON.parse(request(app, "GET", path).body).fetch("members").map { |m| m.fetch("value") }, mode
    end
  end

  def test_two_mounts_do_not_share_mapping_or_scope
    a = config(:dedicated).build(mount_path: "/dedicated", route_scope: SCOPE)
    b = config(:embedded).build(mount_path: "/embedded", route_scope: SIBLING)
    assert_equal 201, request(a, "POST", "/Users", root: "/dedicated", body: { schemas: [USER], userName: "same" }).status
    assert_equal 201, request(b, "POST", "/Users", root: "/embedded", token: "b", body: { schemas: [USER], userName: "same", title: "Embedded" }).status
    assert_equal 403, request(a, "GET", "/Users", root: "/dedicated", token: "b").status
    assert_equal 403, request(b, "GET", "/Users", root: "/embedded", token: "a").status
    assert_equal 1, CRMable::User.count
    assert_equal 1, E::Assignment.count
    assert_equal "Embedded", E::Assignment.sole.job_title
  end
end
