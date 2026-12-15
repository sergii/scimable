# frozen_string_literal: true

class Comparison
  ENTERPRISE = "urn:ietf:params:scim:schemas:extension:enterprise:2.0:User"
  BADGE = "urn:example:scim:schemas:extension:badge:2.0:User"
  DEVICE = "urn:example:scim:schemas:core:2.0:Device"

  def profile_user(token: "a", name: "alice@example.test")
    request("POST", "/Users", token: token, expect: 201, body: {
      schemas: [USER], userName: name, active: true, externalId: "employee-7",
      name: { givenName: "Alice", familyName: "Example" },
      emails: [{ type: "work", value: "alice@work.test", primary: true },
        { type: "home", value: "alice@home.test", primary: false }]
    })
  end

  def extension_user(urn, values)
    request("POST", "/Users", expect: 201, body: {
      "schemas" => [USER, urn], "userName" => "alice@example.test", "active" => true, urn => values
    })
  end

  def parity_scenarios
    scenario("PROFILE-01", "Native complex and externalId mapping roundtrip") do
      u = profile_user
      doc = request("GET", path("Users", u))
      assert(doc["externalId"] == "employee-7" && doc.dig("name", "givenName") == "Alice" &&
        doc.dig("name", "familyName") == "Example", "core profile mapping mismatch")
      assert(doc.fetch("emails", []).map { |e| [e["type"], e["value"]] }.sort ==
        [["home", "alice@home.test"], ["work", "alice@work.test"]], "email mapping mismatch")
    end
    scenario("PROFILE-02", "Nested and filtered PATCH preserve unrelated attributes", setup: -> { profile_user }) do |u|
      p = path("Users", u)
      patch(p, { op: "replace", path: "name.givenName", value: "Grace" },
        { op: "replace", path: 'emails[type eq "work"].value', value: "grace@work.test" }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc.dig("name", "givenName") == "Grace" && doc.dig("name", "familyName") == "Example", "name patch mismatch")
      assert(doc.fetch("emails", []).map { |e| [e["type"], e["value"]] }.sort ==
        [["home", "alice@home.test"], ["work", "grace@work.test"]], "value-path patch mismatch")
    end
    scenario("PROFILE-03", "PUT replaces mapped profile and preserves resource ID", setup: -> { profile_user }) do |u|
      p = path("Users", u)
      request("PUT", p, expect: [200, 204], body: { schemas: [USER], userName: "alice@example.test",
        active: true, externalId: "employee-8", name: { givenName: "Grace", familyName: "Example" } })
      doc = request("GET", p)
      assert(doc["id"] == u["id"] && doc["externalId"] == "employee-8" && doc.dig("name", "givenName") == "Grace", "replacement mismatch")
      assert(Array(doc["emails"]).none? { |e| !e["value"].nil? && e["value"] != "" }, "old email values survived")
    end
    scenario("QUERY-01", "Mapped nested filter stays scoped", setup: -> { [profile_user, profile_user(token: "b")] }) do |(a, _)|
      doc = list("Users", 'name.givenName eq "Alice"')
      assert(doc["totalResults"] == 1 && doc["Resources"].map { |r| r["id"] } == [a["id"]], "nested query mismatch")
    end
    scenario("QUERY-02", "Mapped collection filter stays scoped", setup: -> { [profile_user, profile_user(token: "b")] }) do |(a, _)|
      doc = list("Users", 'emails.value eq "alice@home.test"')
      assert(doc["totalResults"] == 1 && doc["Resources"].map { |r| r["id"] } == [a["id"]], "collection query mismatch")
    end
    scenario("ENTERPRISE-01", "Enterprise extension create and read") do
      u = extension_user(ENTERPRISE, { department: "Engineering", employeeNumber: "7" })
      doc = request("GET", path("Users", u))
      assert(Array(doc["schemas"]).include?(ENTERPRISE) && doc.dig(ENTERPRISE, "department") == "Engineering" &&
        doc.dig(ENTERPRISE, "employeeNumber") == "7", "enterprise fields missing")
    end
    scenario("ENTERPRISE-02", "URN-qualified extension PATCH", setup: -> { extension_user(ENTERPRISE, { department: "Engineering", employeeNumber: "7" }) }) do |u|
      p = path("Users", u)
      patch(p, { op: "replace", path: "#{ENTERPRISE}:department", value: "Finance" }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc.dig(ENTERPRISE, "department") == "Finance" && doc.dig(ENTERPRISE, "employeeNumber") == "7", "enterprise patch mismatch")
    end
    scenario("CUSTOM-01", "Custom schema discovery and persisted attribute") do
      schema = request("GET", "/Schemas/#{BADGE}")
      assert(schema["id"] == BADGE && schema.fetch("attributes", []).any? { |a| a["name"] == "badgeCode" }, "custom schema missing")
      u = extension_user(BADGE, { badgeCode: "blue-7" })
      assert(request("GET", path("Users", u)).dig(BADGE, "badgeCode") == "blue-7", "custom attribute missing")
    end
    scenario("CUSTOM-02", "Custom schema PATCH", setup: -> { extension_user(BADGE, { badgeCode: "blue-7" }) }) do |u|
      p = path("Users", u)
      patch(p, { op: "replace", path: "#{BADGE}:badgeCode", value: "red-8" }, expect: [200, 204])
      assert(request("GET", p).dig(BADGE, "badgeCode") == "red-8", "custom patch mismatch")
    end
    scenario("CUSTOM-03", "Custom resource lifecycle and scoped lookup") do
      d = request("POST", "/Devices", expect: 201, body: { schemas: [DEVICE], displayName: "Laptop" })
      p = path("Devices", d)
      request("GET", p, token: "b", expect: 404)
      patch(p, { op: "replace", path: "displayName", value: "Desktop" }, expect: [200, 204])
      assert(request("GET", p)["displayName"] == "Desktop", "device rename mismatch")
      request("DELETE", p, expect: 204)
      request("GET", p, expect: 404)
    end
    scenario("CUSTOM-04", "Custom resource discovery independent of execution") do
      types = request("GET", "/ResourceTypes")
      assert(types.fetch("Resources", []).any? { |r| r["endpoint"] == "/Devices" && r["schema"] == DEVICE }, "device resource not discovered")
    end
    scenario("META-01", "Mapped creation and modification timestamps", setup: -> { user }) do |u|
      p = path("Users", u)
      before = request("GET", p)
      created = before.dig("meta", "created")
      modified = before.dig("meta", "lastModified")
      assert(created.is_a?(String) && modified.is_a?(String), "timestamp mapping missing")
      patch(p, { op: "replace", path: "userName", value: "renamed@example.test" }, expect: [200, 204])
      after = request("GET", p)
      assert(after.dig("meta", "created") == created && after.dig("meta", "lastModified").is_a?(String), "timestamp persistence mismatch")
    end
    scenario("HOOK-01", "Explicit host create hook modifies mapped field") do
      u = request("POST", "/Users", expect: 201, body: { schemas: [USER], userName: "alice@example.test", active: true, title: "Verify me" })
      assert(request("GET", path("Users", u))["title"] == "Host verified", "host create hook absent")
    end
  end
end
