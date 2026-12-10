# frozen_string_literal: true

require "minitest/autorun"
require "rack/mock"
require "scimable/rack"

class NativeUserContractTest < Minitest::Test
  Wire = Scimable::Protocol::UserWire
  Data = Scimable::UserData
  Enterprise = Data::ENTERPRISE

  def setup
    scope = Scimable::Scope.new(tenant_key: "a", directory_key: "one")
    authentication = Scimable::Authentication.new(verify: ->(_) { Scimable::AuthenticatedPrincipal.new(scope: scope, actor_ref: "a") })
    @calls = []
    @policies = []
    @row = nil
    @endpoint = Scimable::Rack::UsersEndpoint.new(authentication: authentication,
      authorize: ->(**args) { @policies << args; true }, adapter: ->(operation:, payload:, **args) {
        @calls << [operation, payload, args]
        case operation
        when :create then @row = payload.merge(id: "u1", group_ids: [], internal_secret: "hidden")
        when :replace then @row = Data.apply_replacement(@row, payload, allow_unassigned_active: true)
        when :patch then @row = Data.apply_patch(@row, payload, allow_unassigned_active: true)
        when :fetch then @row
        end
      }, external_ids: true, profile_attributes: true, enterprise_attributes: true, allow_unassigned_active: true)
  end

  def request(method, path, body = nil)
    response = ::Rack::MockRequest.new(@endpoint).request(method, path,
      "SCRIPT_NAME" => "/scim/Users", "HTTP_AUTHORIZATION" => "Bearer valid",
      "CONTENT_TYPE" => "application/scim+json", input: body && JSON.generate(body))
    [response.status, JSON.parse(response.body)]
  end

  def patch(*operations)
    request("PATCH", "/u1", { schemas: [Wire::PATCH], Operations: operations })
  end

  def test_native_attributes_and_patch_mapping_through_http
    status, document = request("POST", "/", { schemas: [Wire::USER, Enterprise], userName: "Alice", active: false,
      externalId: "EXT", displayName: "Alice A", name: { givenName: "Alice", familyName: "A" },
      emails: [{ value: "old@example.invalid", type: "work", primary: true }], phoneNumbers: [{ value: "123" }],
      Enterprise => { employeeNumber: "E1", costCenter: "C1", manager: { value: "m1" } } })
    assert_equal 201, status
    payload = @calls.last[1]
    assert_equal({ user_name: "Alice", active: false, external_id: "EXT", display_name: "Alice A",
      name: { given_name: "Alice", family_name: "A" }, emails: [{ value: "old@example.invalid", type: "work", primary: true }],
      phone_numbers: [{ value: "123" }], enterprise: { employee_number: "E1", cost_center: "C1", manager: { value: "m1" } } }, payload)
    assert_same payload, @policies.last.fetch(:payload)
    assert_equal "Alice", document.fetch("userName")
    assert_equal "/scim/Users/m1", document.dig(Enterprise, "manager", "$ref")
    refute document.key?("internal_secret")
    before = Marshal.dump(@row)
    status, document = patch({ op: "replace", path: "name", value: { GivenName: "New" } },
      { op: "replace", path: 'emails[type eq "work"].value', value: "new@example.invalid" },
      { op: "replace", path: "#{Enterprise}:manager", value: { value: "m2" } },
      { op: "add", path: Enterprise, value: { department: "Engineering" } },
      { op: "remove", path: "externalId" })
    assert_equal 200, status
    assert_equal({ operations: [{ op: "replace", path: "name", value: { given_name: "New" } },
      { op: "replace", path: 'emails[type eq "work"].value', value: "new@example.invalid" },
      { op: "replace", path: "#{Enterprise}:manager", value: { value: "m2" } },
      { op: "add", path: Enterprise, value: { department: "Engineering" } }, { op: "remove", path: "externalId" }] }, @calls.last[1])
    assert_equal "New", document.dig("name", "givenName")
    assert_equal "A", document.dig("name", "familyName")
    assert_equal "new@example.invalid", document.fetch("emails").first.fetch("value")
    assert_equal "m2", document.dig(Enterprise, "manager", "value")
    assert_equal "Engineering", document.dig(Enterprise, "department")
    refute document.key?("externalId")
    assert_equal false, document.fetch("active")
    original = Marshal.load(before)
    unchanged = Marshal.dump(original)
    assert_equal "New", Data.apply_patch(original, @calls.last[1]).dig(:name, :given_name)
    assert_equal unchanged, Marshal.dump(original)
  end

  def test_put_omission_and_explicit_null_stay_distinct
    assert_equal 201, request("POST", "/", { schemas: [Wire::USER], userName: "Alice", active: false }).first
    status, row = request("PUT", "/u1", { schemas: [Wire::USER], userName: "New" })
    assert_equal 200, status
    refute @calls.last[1].key?(:active)
    assert_equal false, row.fetch("active")
    status, row = request("PUT", "/u1", { schemas: [Wire::USER], userName: "New", active: nil })
    assert_equal 200, status
    assert @calls.last[1].key?(:active)
    assert_nil @calls.last[1].fetch(:active)
    refute row.key?("active")
    refute @row.key?(:active)
  end

  def test_legacy_or_mixed_snapshot_keys_are_not_accepted
    assert_raises(TypeError) { Data.to_wire({ "id" => "u1", user_name: "Alice" }) }
    assert_raises(TypeError) { Data.to_wire({ id: "u1", name: { "givenName" => "Alice" } }) }
    assert_raises(TypeError) { Data.to_wire({ id: "u1", enterprise: { arbitrary: "unknown" } }) }
    assert_equal({ "id" => "u1" }, Data.to_wire({ id: "u1", internal_secret: "hidden" }))
    assert_raises(TypeError) { Data.from_wire({ "name" => { "givenName" => "A", "GivenName" => "B" } }) }
  end
end
