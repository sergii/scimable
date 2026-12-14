# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require "rack/mock"
require "json"
require_relative "../../examples/crmable/rails/application"
require "rails/generators"
%w[install resource doctor].each do |name|
  raise "Generator not discoverable: #{name}" unless Rails::Generators.find_by_namespace("scimable:#{name}")
end

module Batch3Lab
  ROOT = "/scim/v2"
  DB = Dir.mktmpdir("scimable-rails-")
  URL = ENV.fetch("SCIMABLE_BATCH3_DATABASE_URL", "sqlite3:#{DB}/scimable.sqlite3")
  USER = Scimable::Protocol::UserWire::USER
  GROUP = Scimable::Protocol::GroupWire::GROUP
  PATCH = Scimable::Protocol::GroupWire::PATCH
  SCOPE = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "directory-a")
  SIBLING = Scimable::Scope.new(tenant_key: "tenant-a", directory_key: "directory-b")
  FOREIGN = Scimable::Scope.new(tenant_key: "tenant-b", directory_key: "directory-a")
  SCOPES = { "a" => SCOPE, "b" => SIBLING, "c" => FOREIGN }.freeze
  MODELS = [CRMable::Membership, CRMable::Group, CRMable::User, CRMable::Directory]
  # This test only accepts a disposable database. Never drop existing tables.
  ENV["DATABASE_URL"] = URL
  ActiveRecord::Base.establish_connection(URL)
  ActiveRecord::Migration.verbose = false
  Dir.mktmpdir do |destination|
    Scimable::Generators::InstallGenerator.start([], destination_root: destination)
    load Dir.glob("#{destination}/db/migrate/*_install_scimable.rb").fetch(0)
    raise "Use an empty disposable database" if ActiveRecord::Base.connection_pool.with_connection { |db| (MODELS.map(&:table_name) & db.tables).any? }
    InstallScimable.new.migrate(:up)
  end
  AUTH = Scimable::Authentication.new(verify: ->(token) {
    scope = SCOPES[token] || (SCOPE if token == "read-only")
    Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token, compatibility_profile: :strict_rfc) if scope
  })
  CRMable::Application.initialize!
  CONFIG = CRMable.configure(authentication: AUTH,
    authorize_discovery: ->(principal:) { principal.actor_ref != "read-only" },
    authorize: ->(principal:, operation:, **) { principal.actor_ref != "read-only" || %i[list fetch].include?(operation) })
  APP = CONFIG.build(mount_path: ROOT)
  CRMable::Application.config.x.scimable = CONFIG
  CRMable::Application.routes.draw { mount APP, at: ROOT }
  # Only remove the schema created by this process.
  Minitest.after_run do
    InstallScimable.new.migrate(:down)
    ActiveRecord::Base.connection_pool.disconnect!
    FileUtils.remove_entry(DB)
  end
end

class Batch3AcceptanceTest < Minitest::Test
  include Batch3Lab

  def setup
    MODELS.each(&:delete_all)
    SCOPES.each_value { |s| CRMable::Directory.create!(tenant_key: s.tenant_key, directory_key: s.directory_key) }
  end

  def keys(scope = SCOPE) = { tenant_key: scope.tenant_key, directory_key: scope.directory_key }

  def request(method, path, token: "a", data: nil, expected: 200)
    result = Rack::MockRequest.new(CRMable::Application).request(method, ROOT + path,
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      input: data ? JSON.generate(data) : "")
    assert_equal expected, result.status, result.body[0, 500]
    result.body.empty? ? nil : JSON.parse(result.body)
  end

  def user(name, token: "a", **attributes)
    request("POST", "/Users", token: token, expected: 201,
      data: { schemas: [USER], userName: name }.merge(attributes))
  end

  def group(name, ids, token: "a", expected: 201)
    request("POST", "/Groups", token: token, expected: expected,
      data: { schemas: [GROUP], displayName: name, members: ids.map { |id| { value: id } } })
  end

  def patch(path, *ops, token: "a", expected: 200)
    request("PATCH", path, token: token, expected: expected, data: { schemas: [PATCH], Operations: ops })
  end

  def filter(path, expr, count: 100, token: "a")
    request("GET", "#{path}?#{URI.encode_www_form(filter: expr, count: count)}", token: token)
  end

  def test_engine_mount_and_conservative_discovery
    assert Scimable::Rails.equal?(Scimable::Rack)
    assert Scimable::RailsIntegration::Engine < ::Rails::Engine
    config = request("GET", "/ServiceProviderConfig")
    refute config.fetch("patch").fetch("supported")
    assert_equal %w[User Group], request("GET", "/ResourceTypes").fetch("Resources").map { |r| r.fetch("id") }
    assert_equal 2, request("GET", "/Schemas").fetch("totalResults")
    request("GET", "/Users", token: "invalid", expected: 401)
    request("GET", "/Schemas", token: "read-only", expected: 403)
    request("POST", "/Users", token: "read-only", expected: 403, data: { schemas: [USER], userName: "denied" })
    assert_equal 0, CRMable::User.count
  end

  def test_user_crud_deactivation_and_casefold_uniqueness
    u = user("Straße")
    id = u.fetch("id")
    assert u.fetch("active")
    assert_equal "Straße", request("GET", "/Users/#{id}").fetch("userName")
    request("POST", "/Users", expected: 409, data: { schemas: [USER], userName: "STRASSE" })
    assert_equal "STRASSE", user("STRASSE", token: "b").fetch("userName")
    refute patch("/Users/#{id}", { op: "replace", path: "active", value: false }).fetch("active")
    replaced = request("PUT", "/Users/#{id}", data: { schemas: [USER], userName: "New name" })
    refute replaced.fetch("active")
    assert_equal "New name", replaced.fetch("userName")
    assert patch("/Users/#{id}", { op: "replace", path: "active", value: true }).fetch("active")
    request("DELETE", "/Users/#{id}", expected: 204)
    request("GET", "/Users/#{id}", expected: 404)
  end

  def test_membership_patch_projection_and_delete
    a, b = [user("Ada"), user("Grace")].map { |u| u.fetch("id") }
    g = group("Engineers", [a])
    id = g.fetch("id")
    refute_equal id, group("Engineers", []).fetch("id")
    assert_equal [a], g.fetch("members").map { |m| m.fetch("value") }
    assert_equal [id], request("GET", "/Users/#{a}").fetch("groups").map { |m| m.fetch("value") }
    result = patch("/Groups/#{id}", { op: "add", path: "members", value: [{ value: b }] },
      { op: "remove", path: "members[value eq #{JSON.generate(a)}]" })
    assert_equal [b], result.fetch("members").map { |m| m.fetch("value") }
    assert_empty request("GET", "/Users/#{a}").fetch("groups")
    request("DELETE", "/Users/#{b}", expected: 204)
    assert_empty request("GET", "/Groups/#{id}").fetch("members")
    request("DELETE", "/Groups/#{id}", expected: 204)
    assert_equal 0, CRMable::Membership.count
  end

  def test_generic_arel_filters_scope_count_and_projection
    a = user("Alpha", active: true).fetch("id")
    b = user("Alphabet", active: false).fetch("id")
    user("Alpha", token: "c")
    g = group("Team", [a, b]).fetch("id")
    assert_equal [a], filter("/Users", 'userName sw "AL" and active eq true').fetch("Resources").map { |r| r.fetch("id") }
    assert_equal 2, filter("/Users", 'userName co "pha"', count: 0).fetch("totalResults")
    assert_equal [g], filter("/Groups", "members[value eq #{JSON.generate(a)}]").fetch("Resources").map { |r| r.fetch("id") }
    assert_equal 2, filter("/Users", "groups.value eq #{JSON.generate(g)}").fetch("totalResults")
    projected = request("POST", "/Users/.search", data: { schemas: ["urn:ietf:params:scim:api:messages:2.0:SearchRequest"], filter: 'active eq false', attributes: ["id"] })
    assert_equal [b], projected.fetch("Resources").map { |r| r.fetch("id") }
    refute projected.fetch("Resources").first.key?("active")
    request("GET", "/Users?#{URI.encode_www_form(filter: 'meta.version pr')}", expected: 400)
  end

  def test_scope_isolation_and_database_constraints
    local = user("local").fetch("id")
    remote = user("remote", token: "b").fetch("id")
    g = group("Local", [local]).fetch("id")
    request("GET", "/Users/#{remote}", expected: 404)
    request("GET", "/Groups/#{g}", token: "b", expected: 404)
    group("Bad", [remote], expected: 400)
    assert_raises(ActiveRecord::InvalidForeignKey) { CRMable::Membership.create!(keys.merge(group_id: g, user_id: remote)) }
    assert_raises(ActiveRecord::RecordNotUnique) { CRMable::User.create!(keys.merge(scim_id: local, user_name: "other", name_key: "other", active: true)) }
    # Same resource id can exist in a different directory, not just distinct UUIDs.
    CRMable::User.create!(keys(SIBLING).merge(scim_id: local, user_name: "Same ID", name_key: "same id", active: true))
    assert_equal "local", request("GET", "/Users/#{local}").fetch("userName")
    assert_equal "Same ID", request("GET", "/Users/#{local}", token: "b").fetch("userName")
    assert_equal 1, CRMable::Membership.count
  end

  def test_late_patch_failure_rolls_back_and_active_storage_policy
    a = user("Alice").fetch("id")
    b = user("Bob", token: "b").fetch("id")
    g = group("Before", [a]).fetch("id")
    patch("/Groups/#{g}", { op: "replace", path: "displayName", value: "After" },
      { op: "add", path: "members", value: [{ value: b }] }, expected: 400)
    assert_equal "Before", request("GET", "/Groups/#{g}").fetch("displayName")
    patch("/Users/#{a}", { op: "replace", path: "userName", value: "After" }, { op: "remove", path: "active" }, expected: 400)
    assert_equal "Alice", request("GET", "/Users/#{a}").fetch("userName")
    assert_raises(TypeError) do
      CONFIG.storage.transaction(scope: SCOPE) do
        CRMable::User.where(keys).update_all(user_name: "Temporary")
        raise ActiveRecord::Rollback
      end
    end
    assert_equal "Alice", CRMable::User.find_by!(keys.merge(scim_id: a)).user_name
    assert_raises(TypeError) { ActiveRecord::Base.transaction { CONFIG.storage.transaction(scope: SCOPE) { true } } }
  end

  def test_postgresql_concurrent_writes_or_sqlite_constraints
    if ActiveRecord::Base.connection_pool.with_connection { |db| db.adapter_name } == "PostgreSQL"
      # Competing writes use the same directory lock and DB uniqueness constraint.
      start = Queue.new
      ready = Queue.new
      workers = 2.times.map do
        Thread.new do
          ready << true
          start.pop
          response = Rack::MockRequest.new(CRMable::Application).post(ROOT + "/Users",
            "HTTP_AUTHORIZATION" => "Bearer a", "CONTENT_TYPE" => "application/scim+json",
            input: JSON.generate(schemas: [USER], userName: "Concurrent"))
          response.status
        end
      end
      2.times { ready.pop; start << true }
      assert_equal [201, 409], workers.map(&:value).sort
      assert_equal 1, CRMable::User.where(keys).where(name_key: "concurrent").count
      ids = [user("One"), user("Two")].map { |u| u.fetch("id") }
      gid = group("Concurrent group", []).fetch("id")
      gate = Queue.new
      workers = ids.map do |id|
        Thread.new do
          gate.pop
          Rack::MockRequest.new(CRMable::Application).patch(ROOT + "/Groups/" + gid,
            "HTTP_AUTHORIZATION" => "Bearer a", "CONTENT_TYPE" => "application/scim+json",
            input: JSON.generate(schemas: [PATCH], Operations: [{ op: "add", path: "members", value: [{ value: id }] }])).status
        end
      end
      2.times { gate << true }
      assert_equal [200, 200], workers.map(&:value)
      assert_equal ids.sort, request("GET", "/Groups/#{gid}").fetch("members").map { |m| m.fetch("value") }.sort
    else
      assert_equal 1, ActiveRecord::Base.connection_pool.with_connection { |db| db.select_value("PRAGMA foreign_keys").to_i }
      assert CONFIG.storage.verify!
    end
  end

  def test_dedicated_mapping_uses_same_contract_and_requires_explicit_security
    mapping = { users: CRMable::User, groups: CRMable::Group,
      directory: CRMable::Directory, membership: CRMable::Membership }
    permissions = { authentication: AUTH, authorize: ->(**) { true }, authorize_discovery: ->(**) { true } }
    config = Scimable::RailsIntegration.dedicated(**mapping, **permissions, scale: true)
    app = config.build(mount_path: ROOT)
    assert_instance_of Scimable::RailsIntegration::Configuration, config
    assert config.storage.verify!
    http = Rack::MockRequest.new(->(env) { app.call(env.merge("SCRIPT_NAME" => ROOT)) })
    result = http.post("/Users", "HTTP_AUTHORIZATION" => "Bearer a", "CONTENT_TYPE" => "application/scim+json",
      input: JSON.generate(schemas: [USER], userName: "Dedicated"))
    assert_equal 201, result.status
    id = JSON.parse(result.body).fetch("id")
    assert_equal "Dedicated", request("GET", "/Users/#{id}").fetch("userName")
    assert result["etag"], "Scale option was not forwarded"
    assert_equal 404, http.get("/Users/#{id}", "HTTP_AUTHORIZATION" => "Bearer c").status
    assert_equal 401, http.get("/Users").status
    permissions.each_key do |missing|
      assert_raises(ArgumentError) { Scimable::RailsIntegration.dedicated(**mapping, **permissions.reject { |k, _| k == missing }) }
    end
    assert_raises(ArgumentError) { Scimable::RailsIntegration.dedicated(**mapping.merge(users: CRMable::Group), **permissions).build(mount_path: ROOT) }
    assert_raises(ArgumentError) { Scimable::RailsIntegration.dedicated(**mapping, **permissions.merge(authorize: nil)) }
    denied = Scimable::RailsIntegration.dedicated(**mapping, **permissions.merge(authorize: ->(**) { false }, authorize_discovery: ->(**) { false })).build(mount_path: ROOT)
    denied_http = Rack::MockRequest.new(->(env) { denied.call(env.merge("SCRIPT_NAME" => ROOT)) })
    assert_equal 403, denied_http.get("/Users", "HTTP_AUTHORIZATION" => "Bearer a").status
    assert_equal 403, denied_http.get("/Schemas", "HTTP_AUTHORIZATION" => "Bearer a").status
  end

  def test_install_generator_refuses_legacy_and_custom_layouts_before_writes
    cases = {
      "app/models/scim_user.rb" => "class ScimUser < ApplicationRecord; end\n",
      "app/models/scim.rb" => "class Scim; end\n",
      "app/models/scim/user.rb" => "module Scim; class User; end; end\n",
      "db/migrate/20260101000000_install_scimable.rb" => "# Existing migration\n"
    }
    cases.each do |path, content|
      Dir.mktmpdir do |destination|
        target = File.join(destination, path)
        FileUtils.mkdir_p(File.dirname(target))
        File.write(target, content)
        generator = Scimable::Generators::InstallGenerator.new([], {}, destination_root: destination)
        error = assert_raises(::Thor::Error) { generator.install_files }
        assert_includes error.message, "No files changed"
        assert_equal content, File.read(target)
        refute File.exist?(File.join(destination, "app/models/scim/directory.rb"))
        refute File.exist?(File.join(destination, "config/initializers/scimable.rb"))
      end
    end
  end

  def test_generators_and_doctor
    assert CONFIG.storage.verify!
    Dir.mktmpdir do |destination|
      Scimable::Generators::InstallGenerator.start([], destination_root: destination)
      Scimable::Generators::InstallGenerator.start([], destination_root: destination)
      assert_equal 1, Dir.glob("#{destination}/db/migrate/*_install_scimable.rb").size
      %w[directory user group membership].each do |kind|
        file = File.join(destination, "app/models/scim/#{kind}.rb")
        assert File.file?(file)
        assert_includes File.read(file), "module Scim"
        refute File.exist?(File.join(destination, "app/models/scim_#{kind}.rb"))
      end
      Scimable::Generators::ResourceGenerator.start(%w[users CRMable::User], destination_root: destination)
      assert_includes File.read(File.join(destination, "config/scimable/users.rb")), "CRMable::User"
      refute File.exist?(File.join(destination, "config/routes.rb"))
      Scimable::Generators::DoctorGenerator.start([], destination_root: destination)
    end
    assert_raises(ArgumentError) { Scimable::RailsIntegration::Resource.new(kind: :users, model: CRMable::User, id: :tenant_key, label: :user_name, folded_label: :name_key, active: :active) }
  end
end
