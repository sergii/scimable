# frozen_string_literal: true

abort "Test environment required" unless ENV["RAILS_ENV"] == "test"
require "rails"
require "action_controller/railtie"
require "minitest/autorun"
require "securerandom"
require "monitor"
require "scimable/rails"
require "scimable/testing/list_page"
require "scimable/testing/wire_user_adapter"

# Synthetic host, not a production persistence adapter. Every mutation stages a
# scoped snapshot and publishes it only after all resource changes succeed.
class UnifiedMountHost
  UserWire = Scimable::Protocol::UserWire
  ENTERPRISE = Scimable::Protocol::EnterpriseUserAttributes::URN
  attr_accessor :fail_cleanup

  def reset!
    @lock = Monitor.new
    @state = {}
    @revoked = []
    @fail_cleanup = false
  end

  def verify(token)
    @lock.synchronize do
      return unless %w[a b a-two readonly].include?(token) && !@revoked.include?(token)
      scope = Scimable::Scope.new(tenant_key: token == "b" ? "b" : "a", directory_key: token == "a-two" ? "two" : "one")
      Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: token)
    end
  end

  def revoke(token)
    @lock.synchronize { @revoked << token }
  end

  def authorize(principal:, scope:, operation:, **)
    principal.scope.equal?(scope) && (principal.actor_ref != "readonly" || %i[list fetch].include?(operation))
  end

  def discovery(principal:)
    principal.actor_ref != "readonly"
  end

  def users(**args)
    dispatch(:users, **args)
  end

  def groups(**args)
    dispatch(:groups, **args)
  end

  private

  def dispatch(kind, scope:, operation:, resource_id:, payload:, query:)
    raise Scimable::InvalidRequest unless query.nil? || query.instance_of?(Scimable::ListQuery)
    @lock.synchronize do
      key = [scope.tenant_key, scope.directory_key]
      staged = (@state[key] || { users: {}, groups: {} }).deep_dup
      rows = staged.fetch(kind)
      if operation == :list
        page = Scimable::Testing::ListPage.public_send(kind, query, rows.values)
        return Scimable::ListResult.new(rows: page.rows.map { |row| snapshot(kind, row, staged) }, total_results: page.total_results)
      end
      return snapshot(kind, rows.fetch(resource_id) { raise Scimable::NotFound }, staged) if operation == :fetch
      id = operation == :create ? SecureRandom.uuid : resource_id
      old = rows.fetch(id) { raise Scimable::NotFound } unless operation == :create
      if operation == :remove
        rows.delete(id)
        if kind == :users
          rows.each_value do |row|
            extension = row[ENTERPRISE]
            next unless extension&.dig("manager", "value") == id
            extension.delete("manager")
            row.delete(ENTERPRISE) if extension.empty?
          end
          staged.fetch(:groups).each_value.with_index do |group, index|
            group[:member_ids] = group.fetch(:member_ids) - [id]
            raise IOError, "private cleanup failure" if @fail_cleanup && index == 1
          end
        end
        result = true
      elsif kind == :users
        result = case operation
        when :patch then UserWire.apply_patch(old, payload)
        when :replace then UserWire.apply_replacement(old, payload)
        else payload.merge("id" => id)
        end
        raise Scimable::Conflict if rows.any? { |other, row| other != id && row.fetch("userName").casecmp?(result.fetch("userName")) }
        manager_id = result.dig(ENTERPRISE, "manager", "value")
        raise Scimable::InvalidRequest if manager_id && (manager_id == id || !rows.key?(manager_id))
        rows[id] = result
      else
        expected_scope = scope
        changes = Scimable::GroupChanges.new(resolve_member: ->(scope:, member_id:) { scope.equal?(expected_scope) && staged.fetch(:users).key?(member_id) })
        if operation == :patch
          result = old.except(:external_id)
          external_id = old[:external_id]
          payload.fetch(:operations).each do |change|
            external_id = validate_external_id(change[:external_id]) if change.key?(:external_id)
            attributes = change.except(:external_id)
            result = changes.patch(scope: scope, original: result, payload: attributes) unless attributes.empty?
          end
        else
          result = changes.replacement(scope: scope, id: id, payload: payload.except(:external_id), current: old ? old.fetch(:member_ids) : [])
          external_id = validate_external_id(payload[:external_id])
        end
        result = result.merge(external_id: external_id)
        rows[id] = result
      end
      @state[key] = staged.deep_dup
      operation == :remove ? result : snapshot(kind, result, staged)
    end
  end

  def snapshot(kind, row, staged)
    result = row.deep_dup
    return result unless kind == :users
    result["group_ids"] = staged.fetch(:groups).values.select { |group| group.fetch(:member_ids).include?(row.fetch("id")) }.map { |group| group.fetch(:id) }
    result
  end

  def validate_external_id(value)
    return nil if value.nil?
    raise Scimable::InvalidRequest unless value.is_a?(String) && value.valid_encoding? && !value.strip.empty? && value.bytesize <= 1024
    value
  end
end

class UnifiedMountApplication < Rails::Application
  config.root = File.expand_path(__dir__)
  config.eager_load = false
  config.secret_key_base = "synthetic-unified-mount-only"
  config.logger = Logger.new(File::NULL)
  config.hosts.clear
end
UnifiedMountApplication.initialize!
HOST = UnifiedMountHost.new
AUTH = Scimable::Authentication.new(verify: HOST.method(:verify))
USERS = Scimable::Rails::UsersEndpoint.new(authentication: AUTH, authorize: HOST.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(HOST.method(:users)), external_ids: true, profile_attributes: true, enterprise_attributes: true, groups_path: "/identity/scim/Groups")
GROUPS = Scimable::Rails::GroupsEndpoint.new(authentication: AUTH, authorize: HOST.method(:authorize), adapter: HOST.method(:groups), external_ids: true)
DISCOVERY = Scimable::Rails::DiscoveryEndpoint.new(authentication: AUTH, authorize: HOST.method(:discovery), users: USERS, groups: GROUPS)
UnifiedMountApplication.routes.draw do
  mount USERS, at: "/identity/scim/Users"
  mount GROUPS, at: "/identity/scim/Groups"
  mount DISCOVERY, at: "/identity/scim"
  get "/health", to: ->(_) { [200, { "content-type" => "text/plain" }, ["ok"]] }
end

class UnifiedMountTest < Minitest::Test
  ROOT = "/identity/scim"
  USER = Scimable::Protocol::UserWire::USER
  GROUP = Scimable::Protocol::GroupWire::GROUP
  PATCH = Scimable::Protocol::GroupWire::PATCH
  ENTERPRISE = Scimable::Protocol::EnterpriseUserAttributes::URN

  def setup
    HOST.reset!
    @session = ActionDispatch::Integration::Session.new(UnifiedMountApplication)
  end

  def request(method, path, token: "a", body: nil, status: 200)
    headers = { "Accept" => "application/scim+json" }
    headers["Authorization"] = "Bearer #{token}" if token
    headers["Content-Type"] = "application/scim+json" if body
    @session.public_send(method, path, params: (JSON.generate(body) if body), headers: headers)
    response = @session.response
    assert_equal status, response.status, response.body
    if status == 204
      assert_empty response.body
      return
    end
    assert_equal "application/scim+json", response.media_type
    JSON.parse(response.body)
  end

  def user(name = "person@example.invalid", token: "a", **attrs)
    request(:post, "#{ROOT}/Users", token: token, status: 201, body: { schemas: [USER], userName: name }.merge(attrs))
  end

  def group(name = "Engineering", members: [], token: "a", **attrs)
    request(:post, "#{ROOT}/Groups", token: token, status: 201, body: { schemas: [GROUP], displayName: name, members: members.map { |id| { value: id } } }.merge(attrs))
  end

  def location(row)
    row.fetch("meta").fetch("location")
  end

  def patch(row, *ops, token: "a", status: 200)
    request(:patch, location(row), token: token, status: status, body: { schemas: [PATCH], Operations: ops })
  end

  def ids(group)
    group.fetch("members").map { |m| m.fetch("value") }
  end

  def test_discovery_drives_actual_resource_routes
    types = request(:get, "#{ROOT}/ResourceTypes").fetch("Resources")
    assert_equal %w[User Group], types.map { |row| row.fetch("id") }
    types.each do |type|
      assert_equal type, request(:get, location(type))
      schema = request(:get, "#{ROOT}/Schemas/#{type.fetch('schema')}")
      assert_equal schema, request(:get, location(schema))
      assert_equal 0, request(:get, ROOT + type.fetch("endpoint")).fetch("totalResults")
    end
    assert_equal %w[User EnterpriseUser Group], request(:get, "#{ROOT}/Schemas").fetch("Resources").map { |r| r.fetch("name") }
    @session.get("/health")
    assert_equal "ok", @session.response.body
  end

  def test_entra_lookup_and_membership_lifecycle
    person = user(externalId: "EMP", name: { givenName: "Ada" })
    found = request(:get, "#{ROOT}/Users?" + URI.encode_www_form(filter: 'externalId eq "EMP"'))
    assert_equal [person], found.fetch("Resources")
    team = group(externalId: "TEAM")
    2.times do
      changed = patch(team, { op: "Add", path: "members", value: [{ value: person.fetch("id"), "$ref" => nil }] })
      assert_equal [person.fetch("id")], ids(changed)
    end
    result = request(:get, "#{ROOT}/Groups?" + URI.encode_www_form(filter: 'displayName eq "engineering"', excludedAttributes: 'members'))
    assert_equal 1, result.fetch("totalResults")
    refute result.fetch("Resources").first.key?("members")
    2.times do
      changed = patch(team, { op: "remove", path: "members[value eq \"#{person.fetch('id')}\"]" })
      assert_empty ids(changed)
    end
  end

  def test_okta_put_and_group_patch_do_not_change_server_identity
    person = user
    team = group
    result = request(:put, location(person), body: { schemas: [USER], id: person.fetch("id"), userName: "new@example.invalid", active: false })
    assert_equal person.fetch("id"), result.fetch("id")
    assert_equal false, result.fetch("active")
    changed = patch(team, { op: "replace", value: { id: team.fetch("id"), displayName: "Renamed", members: [{ value: person.fetch("id"), display: "Ignored label" }] } })
    assert_equal team.fetch("id"), changed.fetch("id")
    assert_equal [person.fetch("id")], ids(changed)
    assert_equal "Renamed", changed.fetch("displayName")
    patch(team, { op: "replace", value: { id: "forged", displayName: "Wrong" } }, status: 400)
    assert_equal changed, request(:get, location(team))
  end

  def test_scope_isolation_and_atomic_group_patch
    own = user
    foreign = user(token: "b")
    other_directory = user(token: "a-two")
    team = group(members: [own.fetch("id")])
    [foreign, other_directory].each do |person|
      patch(team, { op: "replace", path: "displayName", value: "Changed" }, { op: "add", path: "members", value: [{ value: person.fetch("id") }] }, status: 400)
      assert_equal team, request(:get, location(team))
    end
    %w[b a-two].each do |token|
      request(:get, location(team), token: token, status: 404)
      request(:delete, location(own), token: token, status: 404)
      assert_equal 0, request(:get, "#{ROOT}/Groups", token: token).fetch("totalResults")
    end
  end

  def test_deactivation_preserves_memberships_and_delete_cleans_them
    person = user
    team = group(members: [person.fetch("id")])
    second = group("Second", members: [person.fetch("id")])
    assert_equal false, patch(person, { op: "replace", path: "active", value: false }).fetch("active")
    assert_equal team, request(:get, location(team))
    assert_equal true, patch(person, { op: "replace", path: "active", value: true }).fetch("active")
    request(:delete, location(person), status: 204)
    request(:get, location(person), status: 404)
    [team, second].each { |row| assert_empty ids(request(:get, location(row))) }
    replacement = user
    refute_equal person.fetch("id"), replacement.fetch("id")
    assert_empty ids(request(:get, location(team)))
  end

  def test_host_cleanup_failure_rolls_back_all_resources
    person = user
    first = group(members: [person.fetch("id")])
    second = group("Second", members: [person.fetch("id")])
    before = request(:get, location(person))
    HOST.fail_cleanup = true
    error = request(:delete, location(person), status: 500)
    refute_includes JSON.generate(error), "private cleanup failure"
    assert_equal before, request(:get, location(person))
    assert_equal first, request(:get, location(first))
    assert_equal second, request(:get, location(second))
    HOST.fail_cleanup = false
    request(:delete, location(person), status: 204)
    assert_empty ids(request(:get, location(first)))
  end

  def test_shared_authentication_but_separate_discovery_policy
    paths = ["#{ROOT}/Users", "#{ROOT}/Groups", "#{ROOT}/Schemas"]
    paths.each { |path| request(:get, path, token: nil, status: 401) }
    request(:get, paths[0], token: "readonly")
    request(:get, paths[1], token: "readonly")
    request(:get, paths[2], token: "readonly", status: 403)
    request(:post, paths[0], token: "readonly", status: 403, body: { schemas: [USER], userName: "denied" })
    request(:post, paths[1], token: "readonly", status: 403, body: { schemas: [GROUP], displayName: "Denied" })
    HOST.revoke("a")
    paths.each { |path| request(:get, path, status: 401) }
    paths.each { |path| request(:get, path, token: "b") }
  end
  def test_enterprise_discovery_and_round_trip
    type = request(:get, "#{ROOT}/ResourceTypes/User")
    assert_equal [{ "schema" => ENTERPRISE, "required" => false }], type.fetch("schemaExtensions")
    schema = request(:get, "#{ROOT}/Schemas/#{ENTERPRISE}")
    assert_equal schema, request(:get, location(schema))
    assert_equal %w[employeeNumber costCenter organization division department manager], schema.fetch("attributes").map { |a| a.fetch("name") }
    boss = user("boss")
    person = user("employee", schemas: [USER, ENTERPRISE], ENTERPRISE => {
      employeeNumber: "E-42", costCenter: "R&D", organization: "CRMable", division: "Product", department: "Engineering",
      manager: { value: boss.fetch("id"), "$ref" => location(boss), displayName: "Untrusted" }
    })
    assert_equal [USER, ENTERPRISE], person.fetch("schemas")
    assert_equal({ "value" => boss.fetch("id"), "$ref" => location(boss) }, person.dig(ENTERPRISE, "manager"))
    assert_equal "R&D", person.dig(ENTERPRISE, "costCenter")
    assert_equal person, request(:get, location(person))
    scope = HOST.verify("a").scope
    snapshot = HOST.users(scope: scope, operation: :fetch, resource_id: person.fetch("id"), payload: nil, query: nil)
    assert_equal({ "value" => boss.fetch("id") }, snapshot.dig(ENTERPRISE, "manager"))
  end

  def test_enterprise_patch_and_put_clear_optional_attributes
    boss = user("boss")
    person = user("employee")
    changed = patch(person, { op: "add", value: { ENTERPRISE => { department: "Engineering", manager: { value: boss.fetch("id"), "$ref" => location(boss) } } } })
    assert_equal "Engineering", changed.dig(ENTERPRISE, "department")
    changed = patch(person, { op: "replace", path: "#{ENTERPRISE}:department", value: "Product" }, { op: "remove", path: "#{ENTERPRISE}:manager.value" })
    assert_equal({ "department" => "Product" }, changed.fetch(ENTERPRISE))
    changed = patch(person, { op: "remove", path: ENTERPRISE })
    assert_equal [USER], changed.fetch("schemas")
    refute changed.key?(ENTERPRISE)
    changed = request(:put, location(person), body: { schemas: [ENTERPRISE, USER], userName: "employee", ENTERPRISE => { employeeNumber: "42" } })
    assert_equal "42", changed.dig(ENTERPRISE, "employeeNumber")
    changed = request(:put, location(person), body: { schemas: [USER], userName: "employee" })
    refute changed.key?(ENTERPRISE)
  end

  def test_enterprise_reference_scope_and_invalid_input_are_atomic
    own = user("employee")
    foreign = user("foreign", token: "b")
    other = user("other", token: "a-two")
    team = group
    [own, foreign, other, team].each do |target|
      patch(own, { op: "replace", path: "active", value: false }, { op: "replace", path: "#{ENTERPRISE}:manager.value", value: target.fetch("id") }, status: 400)
      assert_equal own, request(:get, location(own))
    end
    boss = user("boss")
    ["https://other.invalid/#{boss.fetch('id')}", "/scim/v2/Users/#{boss.fetch('id')}", location(own)].each do |ref|
      patch(own, { op: "add", path: "#{ENTERPRISE}:manager", value: { value: boss.fetch("id"), "$ref" => ref } }, status: 400)
    end
    request(:post, "#{ROOT}/Users", status: 400, body: { schemas: [USER], userName: "invalid", ENTERPRISE => { department: "X" } })
    assert_equal own, request(:get, location(own))
  end

  def test_manager_cleanup_is_atomic_with_group_cleanup
    boss = user("boss")
    person = user("employee", schemas: [USER, ENTERPRISE], ENTERPRISE => { manager: { value: boss.fetch("id") } })
    team = group(members: [boss.fetch("id")])
    second = group("Second", members: [boss.fetch("id")])
    patch(boss, { op: "replace", path: "active", value: false })
    assert_equal person, request(:get, location(person))
    HOST.fail_cleanup = true
    request(:delete, location(boss), status: 500)
    assert_equal person, request(:get, location(person))
    assert_equal team, request(:get, location(team))
    HOST.fail_cleanup = false
    request(:delete, location(boss), status: 204)
    assert_equal [USER], request(:get, location(person)).fetch("schemas")
    [team, second].each { |row| assert_empty ids(request(:get, location(row))) }
  end


  def test_reverse_projection_tracks_group_mutations_without_separate_storage
    person = user
    assert_empty person.fetch("groups")
    team = group(members: [person.fetch("id")])
    second = group("Second", members: [person.fetch("id")])
    expected = [team, second].map { |row| { "value" => row.fetch("id"), "$ref" => location(row), "type" => "direct" } }
    current = request(:get, location(person))
    assert_equal expected, current.fetch("groups")
    assert_equal [current], request(:get, "#{ROOT}/Users").fetch("Resources")
    expected.each { |ref| assert_includes ids(request(:get, ref.fetch("$ref"))), person.fetch("id") }
    assert_equal expected, patch(person, { op: "replace", path: "active", value: false }).fetch("groups")
    patch(team, { op: "remove", path: "members" })
    assert_equal [expected.last], request(:get, location(person)).fetch("groups")
    request(:delete, location(second), status: 204)
    assert_empty request(:get, location(person)).fetch("groups")
  end

  def test_group_projection_is_scoped_and_cannot_be_written_through_users
    own = user
    team = group(members: [own.fetch("id")])
    %w[b a-two].each do |token|
      foreign = user(token: token, groups: [{ value: team.fetch("id") }])
      assert_empty foreign.fetch("groups")
      assert_empty request(:get, location(foreign), token: token).fetch("groups")
      request(:get, location(own), token: token, status: 404)
    end
    current = request(:get, location(own))
    assert_equal [team.fetch("id")], current.fetch("groups").map { |row| row.fetch("value") }
    result = request(:put, location(own), body: { schemas: [USER], userName: own.fetch("userName"), groups: [] })
    assert_equal current, result
    assert_equal team, request(:get, location(team))
    [ { op: "replace", path: "groups", value: [] }, { op: "remove", path: "GROUPS[value eq \"x\"]" },
      { op: "add", value: { Groups: [{ value: "forged" }] } }, { op: "replace", path: "groups.value", value: "forged" } ].each do |operation|
      result = patch(own, { op: "replace", path: "active", value: false }, operation, status: 400)
      assert_equal "mutability", result.fetch("scimType")
      assert_equal current, request(:get, location(own))
    end
    request(:post, "#{ROOT}/Users", status: 400, body: { schemas: [USER], userName: "duplicate", groups: [], Groups: [] })
  end

  def test_group_projection_discovery_and_opt_in_configuration
    schema = request(:get, "#{ROOT}/Schemas/#{USER}")
    attr = schema.fetch("attributes").find { |item| item.fetch("name") == "groups" }
    assert_equal "readOnly", attr.fetch("mutability")
    assert_equal true, attr.fetch("multiValued")
    assert_equal %w[value $ref type], attr.fetch("subAttributes").map { |item| item.fetch("name") }
    assert attr.fetch("subAttributes").all? { |item| item.fetch("mutability") == "readOnly" }
    assert_equal ["Group"], attr.fetch("subAttributes")[1].fetch("referenceTypes")
    args = { authentication: AUTH, authorize: HOST.method(:authorize), adapter: Scimable::Testing::WireUserAdapter.new(HOST.method(:users)) }
    ["https://foreign.invalid/Groups", "//foreign.invalid/Groups", "/a/../Groups", "/Groups?x=y", "/Groups/", false].each do |path|
      assert_raises(ArgumentError) { Scimable::Rails::UsersEndpoint.new(**args, groups_path: path) }
    end
    assert_raises(ArgumentError) { Scimable::Rails::DiscoveryEndpoint.new(authentication: AUTH, authorize: HOST.method(:discovery), users: USERS) }
    endpoint = Scimable::Rails::UsersEndpoint.new(**args)
    person = user
    response = Rack::MockRequest.new(endpoint).get("/#{person.fetch('id')}", "HTTP_AUTHORIZATION" => "Bearer a")
    assert_equal 200, response.status
    refute JSON.parse(response.body).key?("groups")
    response = Rack::MockRequest.new(DISCOVERY).get("/Schemas", "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => "/wrong")
    assert_equal 500, response.status
  end

  def test_invalid_group_projection_from_host_fails_closed
    [nil, "group", ["group", "group"], ["../secret"], ["https://foreign.invalid"], [1]].each do |projection|
      endpoint = Scimable::Rails::UsersEndpoint.new(authentication: AUTH, authorize: HOST.method(:authorize),
        adapter: ->(**) { { id: "person", user_name: "person", active: true, group_ids: projection } }, groups_path: "/identity/scim/Groups")
      response = Rack::MockRequest.new(endpoint).get("/person", "HTTP_AUTHORIZATION" => "Bearer a")
      assert_equal 500, response.status
      assert_equal "Internal provisioning error", JSON.parse(response.body).fetch("detail")
    end
  end

  def test_emulated_entra_update_and_deactivation
    person = user("entra@example.invalid", token: "b", name: { givenName: "Mock", familyName: "Tester" }, emails: [{ type: "work", value: "old@example.invalid", primary: true }, { type: "home", value: "home@example.invalid" }])
    operations = [
      { op: "Replace", path: "displayName", value: "Mock Tester" },
      { op: "Replace", path: "name.givenName", value: "Updated" },
      { op: "Replace", path: "name.familyName", value: "Tester" },
      { op: "Replace", path: "active", value: "True" },
      { op: "Replace", path: 'emails[type eq "work"].value', value: "entra@example.invalid" },
      { op: "Replace", path: "#{ENTERPRISE}:department", value: "QA" }
    ]
    updated = patch(person, *operations, token: "b")
    assert_equal true, updated.fetch("active")
    assert_equal "Updated", updated.dig("name", "givenName")
    assert_equal "QA", updated.dig(ENTERPRISE, "department")
    assert_equal ["entra@example.invalid", "home@example.invalid"], updated.fetch("emails").map { |item| item.fetch("value") }
    assert_equal true, updated.fetch("emails").first.fetch("primary")
    assert_equal false, patch(person, { op: "Replace", path: "active", value: "False" }, token: "b").fetch("active")
    assert_equal false, request(:get, location(person), token: "b").fetch("active")
    request(:patch, location(person), token: "a", status: 404, body: { schemas: [PATCH], Operations: operations })
    before = request(:get, location(person), token: "b")
    error = patch(person, { op: "Replace", path: "active", value: "True" }, { op: "Replace", path: 'emails[type eq "missing"].value', value: "new@example.invalid" }, token: "b", status: 400)
    assert_equal "noTarget", error.fetch("scimType")
    assert_equal before, request(:get, location(person), token: "b")
  end


  def test_attribute_projection_on_fetch_and_list_without_mutating_host
    person = user(schemas: [USER, ENTERPRISE], externalId: "EMP", name: { givenName: "Ada", familyName: "Example" },
      emails: [{ value: "work@example.invalid", type: "work", primary: true }],
      ENTERPRISE => { department: "Engineering", costCenter: "R&D" })
    team = group("Engineering", members: [person.fetch("id")], externalId: "TEAM")
    query = URI.encode_www_form(attributes: "name.givenName,EMAILS.value,#{ENTERPRISE}:department,groups.value")
    projected = request(:get, "#{location(person)}?#{query}")
    assert_equal (%w[schemas id name emails groups] + [ENTERPRISE]).sort, projected.keys.sort
    assert_equal({ "givenName" => "Ada" }, projected.fetch("name"))
    assert_equal [{ "value" => "work@example.invalid" }], projected.fetch("emails")
    assert_equal({ "department" => "Engineering" }, projected.fetch(ENTERPRISE))
    assert_equal [{ "value" => team.fetch("id") }], projected.fetch("groups")
    query += "&" + URI.encode_www_form(filter: 'userName eq "person@example.invalid"', count: 1)
    listing = request(:get, "#{ROOT}/Users?#{query}")
    assert_equal 1, listing.fetch("totalResults")
    assert_equal [projected], listing.fetch("Resources")
    excluded = request(:get, "#{location(person)}?" + URI.encode_www_form(excludedAttributes: "id,schemas,name.familyName,emails.primary,#{ENTERPRISE}:costCenter,groups"))
    assert_equal person.fetch("id"), excluded.fetch("id")
    assert_equal({ "givenName" => "Ada" }, excluded.fetch("name"))
    refute excluded.key?("groups")
    assert_equal({ "department" => "Engineering" }, excluded.fetch(ENTERPRISE))
    assert_equal true, request(:get, location(person)).dig("emails", 0, "primary")
    assert_equal "Example", request(:get, location(person)).dig("name", "familyName")
    group_projection = request(:get, "#{location(team)}?attributes=members.value")
    assert_equal %w[id members schemas], group_projection.keys.sort
    assert_equal [{ "value" => person.fetch("id") }], group_projection.fetch("members")
    group_list = request(:get, "#{ROOT}/Groups?" + URI.encode_www_form(filter: 'displayName eq "Engineering"', excludedAttributes: "members,externalId,meta"))
    assert_equal %w[displayName id schemas], group_list.fetch("Resources").sole.keys.sort
    request(:get, "#{location(person)}?attributes=userName", token: "b", status: 404)
  end

  def test_projection_on_mutation_responses_and_invalid_queries
    created = request(:post, "#{ROOT}/Users?attributes=userName", status: 201,
      body: { schemas: [USER], userName: "projected@example.invalid", displayName: "Projected" })
    assert_equal %w[id schemas userName], created.keys.sort
    path = @session.response.headers.fetch("Location")
    assert_equal "Projected", request(:get, path).fetch("displayName")
    updated = request(:patch, "#{path}?attributes=active", body: { schemas: [PATCH], Operations: [{ op: "replace", path: "active", value: false }] })
    assert_equal %w[active id schemas], updated.keys.sort
    assert_equal false, updated.fetch("active")
    ["attributes=name&excludedAttributes=active", "attributes=name..givenName", "attributes=", "attributes=name&attributes=active"].each do |q|
      request(:get, "#{path}?#{q}", status: 400)
    end
    request(:patch, "#{path}?attributes=name&excludedAttributes=active", status: 400,
      body: { schemas: [PATCH], Operations: [{ op: "replace", path: "active", value: true }] })
    assert_equal false, request(:get, path).fetch("active")
  end

  SEARCH = Scimable::Protocol::SearchRequest::SCHEMA

  def search(path = ROOT, token: "a", status: 200, **options)
    request(:post, "#{path}/.search", token: token, status: status, body: { schemas: [SEARCH] }.merge(options))
  end

  def test_resource_search_matches_get_and_is_read_only
    person = user("ada@example.invalid", displayName: "Ada")
    team = group("Engineering", members: [person.fetch("id")])
    user("ada@example.invalid", token: "b")
    group("Engineering", token: "b")
    [["Users", 'userName eq "ADA@example.invalid"', %w[userName groups.value]],
      ["Groups", 'displayName eq "engineering"', %w[displayName members.value]]].each do |kind, filter, attrs|
      path = "#{ROOT}/#{kind}"
      query = URI.encode_www_form(filter: filter, attributes: attrs.join(","), startIndex: 1, count: 1)
      assert_equal request(:get, "#{path}?#{query}"), search(path, filter: filter, attributes: attrs, startIndex: 1, count: 1)
      assert_equal 1, search(path, token: "readonly", count: 0).fetch("totalResults")
      assert_empty search(path, token: "a-two").fetch("Resources")
    end
    assert_equal person.fetch("id"), request(:get, location(person)).fetch("id")
    assert_equal [person.fetch("id")], ids(request(:get, location(team)))
  end

  def test_root_search_projects_and_paginates_across_types
    person = user("ada@example.invalid", displayName: "Ada", externalId: "EMP")
    team = group("Engineering", members: [person.fetch("id")])
    user("private@example.invalid", token: "b")
    group("Private", token: "a-two")
    all = search
    assert_equal 2, all.fetch("totalResults")
    assert_equal [person.fetch("id"), team.fetch("id")], all.fetch("Resources").map { |row| row.fetch("id") }
    assert_equal ["User", "Group"], all.fetch("Resources").map { |row| row.dig("meta", "resourceType") }
    page = search(attributes: ["displayName"], startIndex: 2, count: 1)
    assert_equal 2, page.fetch("totalResults")
    assert_equal 1, page.fetch("itemsPerPage")
    assert_equal({ "id" => team.fetch("id"), "schemas" => [GROUP], "displayName" => "Engineering" }, page.fetch("Resources").sole)
    selected = search(filter: 'meta.resourceType eq "User"', excludedAttributes: %w[externalId groups])
    assert_equal [person.fetch("id")], selected.fetch("Resources").map { |row| row.fetch("id") }
    refute selected.fetch("Resources").sole.key?("externalId")
    refute selected.fetch("Resources").sole.key?("groups")
    assert_empty search(count: 0).fetch("Resources")
    assert_equal 2, search(count: 0).fetch("totalResults")
    assert_equal ["private@example.invalid"], search(token: "b").fetch("Resources").map { |row| row.fetch("userName") }
  end

  def test_search_rejects_invalid_requests_and_credentials
    [ROOT, "#{ROOT}/Users", "#{ROOT}/Groups"].each do |path|
      search(path, token: nil, status: 401)
      search(path, status: 400, attributes: ["id"], excludedAttributes: ["active"])
      search(path, status: 400, count: "1")
      search(path, status: 400, tenant_key: "b")
      search(path, status: 400, attributes: ["name..givenName"])
      search(path, status: 400, sortBy: "id")
      request(:post, "#{path}/.search?count=1", status: 400, body: { schemas: [SEARCH] })
      request(:get, "#{path}/.search", status: 405)
    end
    assert_equal "invalidFilter", search(status: 400, filter: 'userName eq "x"').fetch("scimType")
    search(token: "readonly", status: 403)
  end

  def test_root_search_cannot_bypass_resource_policy_or_mismatched_principal
    calls = []
    allowed = ->(**_) { calls << :allowed; Scimable::ListResult.new(rows: [], total_results: 0) }
    denied = ->(**_) { calls << :denied; raise "Must not dispatch" }
    users = Scimable::Rails::UsersEndpoint.new(authentication: AUTH, authorize: ->(**_) { true }, adapter: allowed)
    groups = Scimable::Rails::GroupsEndpoint.new(authentication: AUTH, authorize: ->(**_) { false }, adapter: denied)
    discovery = Scimable::Rails::DiscoveryEndpoint.new(authentication: AUTH, authorize: ->(**_) { true }, users: users, groups: groups)
    env = ->(filter = nil) do
      payload = { schemas: [SEARCH] }
      payload[:filter] = filter if filter
      Rack::MockRequest.env_for("/.search", method: "POST", input: JSON.generate(payload),
        "CONTENT_TYPE" => "application/scim+json", "HTTP_AUTHORIZATION" => "Bearer a", "SCRIPT_NAME" => ROOT)
    end
    status, _, body = discovery.call(env.call)
    assert_equal 403, status
    refute_includes body.join, "Resources"
    assert_equal [:allowed], calls
    assert_equal 200, discovery.call(env.call('meta.resourceType eq "User"')).first
    different_auth = Scimable::Authentication.new(verify: ->(_) { HOST.verify("b") })
    groups = Scimable::Rails::GroupsEndpoint.new(authentication: different_auth, authorize: ->(**_) { true }, adapter: denied)
    discovery = Scimable::Rails::DiscoveryEndpoint.new(authentication: AUTH, authorize: ->(**_) { true }, users: users, groups: groups)
    assert_equal 403, discovery.call(env.call('meta.resourceType eq "Group"')).first
    refute_includes calls, :denied
  end

  def test_required_group_name_and_active_removal_are_atomic
    person = user
    team = group(members: [person.fetch("id")])
    error = patch(team, { op: "remove", path: "members" }, { op: "remove", path: "displayName" }, status: 400)
    assert_equal "mutability", error.fetch("scimType")
    assert_equal team, request(:get, location(team))
    disabled = patch(person, { op: "replace", path: "active", value: false })
    error = patch(disabled, { op: "replace", path: "userName", value: "changed@example.invalid" }, { op: "remove", path: "active" }, status: 400)
    assert_equal "mutability", error.fetch("scimType")
    assert_equal disabled, request(:get, location(person))
  end

end
