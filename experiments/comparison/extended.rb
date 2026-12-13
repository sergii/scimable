# frozen_string_literal: true

class Comparison
  SEARCH = "urn:ietf:params:scim:api:messages:2.0:SearchRequest"
  BULK_REQUEST = "urn:ietf:params:scim:api:messages:2.0:BulkRequest"
  BULK_RESPONSE = "urn:ietf:params:scim:api:messages:2.0:BulkResponse"

  def bulk(*operations)
    doc = request("POST", "/Bulk", body: { schemas: [BULK_REQUEST], Operations: operations })
    assert(Array(doc["schemas"]).include?(BULK_RESPONSE) && doc["Operations"].is_a?(Array), "invalid BulkResponse")
    doc["Operations"]
  end

  def bulk_user(name, key)
    { method: "POST", path: "/Users", bulkId: key, data: { schemas: [USER], userName: name, active: true } }
  end

  def first_cursor
    page = request("GET", "/Users?cursor=&count=1")
    cursor = page["nextCursor"]
    assert(cursor.is_a?(String) && !cursor.empty? && page["Resources"].is_a?(Array) && page["Resources"].length == 1, "first cursor page not established")
    [page, cursor]
  end

  def extended_scenarios
    scenario("USER-05", "PUT replacement and stable ID", setup: -> { user }) do |u|
      p = path("Users", u)
      request("PUT", p, body: { schemas: [USER], userName: "replacement@example.test", active: false }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc["id"] == u["id"] && doc["userName"] == "replacement@example.test" && doc["active"] == false, "replacement not persisted")
    end
    scenario("GROUP-03", "Remove existing member independently", setup: -> { [user, group] }) do |(u, g)|
      p = path("Groups", g)
      patch(p, { op: "add", path: "members", value: [{ value: u["id"] }] }, expect: [200, 204])
      assert(members(request("GET", p)) == [u["id"]], "membership precondition not established")
      patch(p, { op: "remove", path: "members[value eq #{JSON.generate(u['id'])}]" }, expect: [200, 204])
      assert(members(request("GET", p)).empty?, "member not removed")
    end
    scenario("PAGE-02", "Index pages without overlaps", setup: -> { [user, user(name: "bob@example.test"), user(token: "b")] }) do |(a, b, _)|
      first = request("GET", "/Users?startIndex=1&count=1")
      second = request("GET", "/Users?startIndex=2&count=1")
      assert([first, second].all? { |d| d["totalResults"] == 2 && d["Resources"].size == 1 }, "wrong page metadata")
      assert((first["Resources"] + second["Resources"]).map { |r| r["id"] }.sort == [a["id"], b["id"]].sort, "overlap or foreign page")
    end
    scenario("FILTER-02", "Compound filter and case-insensitive match", setup: -> { [user, user(name: "bob@example.test")] }) do |(a, _)|
      doc = list("Users", 'userName sw "ALICE" and active eq true')
      assert(doc["totalResults"] == 1 && doc["Resources"].map { |r| r["id"] } == [a["id"]], "compound filter mismatch")
    end
    scenario("PROJ-01", "Attribute projection", setup: -> { user }) do |u|
      doc = request("GET", path("Users", u) + "?attributes=id,userName")
      assert(doc["id"] == u["id"] && doc["userName"] == u["userName"] && !doc.key?("active"), "projection mismatch")
    end
    scenario("SEARCH-01", "POST resource search", setup: -> { [user, user(name: "bob@example.test")] }) do |(u, _)|
      doc = request("POST", "/Users/.search", body: { schemas: [SEARCH], filter: 'userName eq "alice@example.test"', count: 10 })
      assert(doc["totalResults"] == 1 && doc["Resources"].map { |r| r["id"] } == [u["id"]], "search mismatch")
    end
    scenario("SORT-01", "Descending userName sort", setup: -> { [user, user(name: "zulu@example.test"), user(name: "beta@example.test")] }) do
      doc = request("GET", "/Users?sortBy=userName&sortOrder=descending&count=3")
      assert(doc["Resources"].map { |r| r["userName"] } == %w[zulu@example.test beta@example.test alice@example.test], "sort mismatch")
    end
    scenario("ETAG-01", "Conditional mutation rejects stale version", setup: -> { user }) do |u|
      p = path("Users", u)
      doc = request("GET", p)
      tag = @last_headers["etag"]
      assert(tag.is_a?(String) && !tag.empty? && doc.dig("meta", "version") == tag, "ETag/version unavailable")
      patch(p, { op: "replace", path: "userName", value: "changed@example.test" }, headers: { "HTTP_IF_MATCH" => tag }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc["userName"] == "changed@example.test" && @last_headers["etag"] != tag, "version did not change")
      patch(p, { op: "replace", path: "userName", value: "stale@example.test" }, headers: { "HTTP_IF_MATCH" => tag }, expect: 412)
      assert(request("GET", p)["userName"] == "changed@example.test", "stale write persisted")
    end
    scenario("ETAG-02", "Conditional GET not modified", setup: -> { user }) do |u|
      p = path("Users", u)
      request("GET", p)
      tag = @last_headers["etag"]
      assert(tag.is_a?(String) && !tag.empty?, "ETag unavailable")
      request("GET", p, headers: { "HTTP_IF_NONE_MATCH" => tag }, expect: 304)
    end
    scenario("CURSOR-01", "Forward cursor pages and no overlap", setup: -> { [user, user(name: "bob@example.test")] }) do |(a, b)|
      page, cursor = first_cursor
      second = request("GET", "/Users?" + URI.encode_www_form(cursor: cursor, count: 1))
      assert(second["Resources"].is_a?(Array) && second["Resources"].size == 1, "second cursor page missing")
      assert((page["Resources"] + second["Resources"]).map { |r| r["id"] }.sort == [a["id"], b["id"]].sort && !second["nextCursor"], "cursor overlap or continuation mismatch")
    end
    scenario("CURSOR-02", "Cursor scope and query binding", setup: -> { [user, user(name: "bob@example.test"), user(token: "b")] }) do
      _, cursor = first_cursor
      request("GET", "/Users?" + URI.encode_www_form(cursor: cursor, count: 1), token: "b", expect: 400)
      request("GET", "/Users?" + URI.encode_www_form(cursor: cursor, count: 2), expect: 400)
    end
    scenario("BULK-01", "Partial outcomes with committed successful operations") do
      rows = bulk(bulk_user("bulk-a@example.test", "a"), bulk_user("bulk-a@example.test", "duplicate"), bulk_user("bulk-b@example.test", "b"))
      assert(rows.map { |r| r["status"].to_s } == %w[201 409 201], "Bulk partial outcomes mismatch")
      assert(list("Users", 'userName eq "bulk-a@example.test"')["totalResults"] == 1, "first bulk result missing or duplicated")
      assert(list("Users", 'userName eq "bulk-b@example.test"')["totalResults"] == 1, "later successful bulk result missing")
    end
    scenario("BULK-02", "Forward bulkId membership reference") do
      rows = bulk({ method: "POST", path: "/Groups", bulkId: "g", data: { schemas: [GROUP], displayName: "Team", members: [{ value: "bulkId:u" }] } },
        bulk_user("bulk-user@example.test", "u"))
      assert(rows.map { |r| r["status"].to_s } == %w[201 201], "Bulk dependency outcome mismatch")
      g, u = rows.map { |r| r.fetch("location").split("/").last }
      assert(members(request("GET", "/Groups/" + URI.encode_www_form_component(g))) == [u], "Bulk membership reference not persisted")
    end
    scenario("DISC-01", "Discovery of core User and Group resource types") do
      doc = request("GET", "/ResourceTypes")
      assert(doc["Resources"].is_a?(Array) && %w[User Group].all? { |name| doc["Resources"].any? { |r| r["name"] == name } }, "resource types missing")
      schemas = request("GET", "/Schemas")
      assert(schemas["Resources"].is_a?(Array) && [USER, GROUP].all? { |id| schemas["Resources"].any? { |r| r["id"] == id } }, "core schemas missing")
    end
  end
end
