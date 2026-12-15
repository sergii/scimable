# frozen_string_literal: true

require "json"
require "rack/mock"
require "uri"
provider = ENV.fetch("COMPARISON_PROVIDER")
abort "Unknown comparison provider" unless %w[scimable scimitar scimaenaga].include?(provider)
require_relative "#{provider}_host"

# One wire-level contract, with no provider-specific response rewriting.
class Comparison
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
  LIST = "urn:ietf:params:scim:api:messages:2.0:ListResponse"
  ERROR = "urn:ietf:params:scim:api:messages:2.0:Error"
  class ContractFailure < StandardError; end

  def initialize
    @http = Rack::MockRequest.new(ComparisonHost.app)
    @results = []
  end

  def assert(condition, label)
    raise ContractFailure, label unless condition
  end

  def request(method, path, token: "a", body: nil, expect: 200, headers: {})
    options = { "HTTP_ACCEPT" => "application/scim+json", "CONTENT_TYPE" => "application/scim+json",
      input: body ? JSON.generate(body) : "" }
    credential = ComparisonHost.respond_to?(:credential) ? ComparisonHost.credential(token) : token
    options["HTTP_AUTHORIZATION"] = "Bearer #{credential}" if credential
    response = @http.request(method, "/scim/v2#{path}", options.merge(headers))
    @last_headers = response.headers
    @trace << { method: method, resource: path.split(/[\/?]/)[1], expected: Array(expect), actual: response.status }
    if response.status == 500
      # Fixtures are synthetic. Record only fixed diagnostic categories, never raw errors.
      error = JSON.parse(response.body) rescue {}
      detail = error.is_a?(Hash) ? error.fetch("detail", "").to_s : ""
      category = case detail
      when /unique constraint|unique violation|recordnotunique/i then "unique_constraint"
      when /Malformed scim_queryable_attributes/i then "host_query_mapping"
      when /undefined method/i then "undefined_method"
      when /key not found/i then "missing_key"
      when /no such column/i then "unknown_column"
      when /operator does not exist|UndefinedFunction/i then "database_operator"
      else "other"
      end
      @trace.last[:diagnostic] = category
    end
    assert(Array(expect).include?(response.status), "#{method} expected #{expect.inspect}, got #{response.status}#{@trace.last[:diagnostic] ? " (#{@trace.last[:diagnostic]})" : ""}")
    if [204, 304].include?(response.status)
      assert(response.body.empty?, "empty response has a body")
      return nil
    end
    begin
      doc = JSON.parse(response.body)
    rescue JSON::ParserError
      raise ContractFailure, "non-JSON response"
    end
    assert(doc.is_a?(Hash), "expected SCIM object")
    if response.status >= 400
      assert(Array(doc["schemas"]).include?(ERROR) && doc["status"].to_s == response.status.to_s, "invalid SCIM error")
    end
    doc
  end

  def user(token: "a", name: "alice@example.test")
    doc = request("POST", "/Users", token: token, expect: 201, body: { schemas: [USER], userName: name, active: true })
    assert(doc["id"].is_a?(String) && !doc["id"].empty? && doc["userName"] == name && doc["active"] == true, "invalid created user")
    doc
  end

  def group(token: "a", name: "Engineering")
    doc = request("POST", "/Groups", token: token, expect: 201, body: { schemas: [GROUP], displayName: name })
    assert(doc["id"].is_a?(String) && !doc["id"].empty? && doc["displayName"] == name, "invalid created group")
    doc
  end

  def path(kind, doc) = "/#{kind}/#{URI.encode_www_form_component(doc.fetch("id"))}"
  def patch(path, *operations, **options) = request("PATCH", path, body: { schemas: [PATCH], Operations: operations }, **options)
  def members(doc) = Array(doc["members"]).map { |m| m.fetch("value") }.sort
  def list(kind, filter, token: "a", count: 100)
    doc = request("GET", "/#{kind}?#{URI.encode_www_form(filter: filter, count: count)}", token: token)
    assert(Array(doc["schemas"]).include?(LIST) && doc["Resources"].is_a?(Array), "invalid list")
    doc
  end

  def scenario(id, title, setup: -> { nil }, &contract)
    ComparisonHost.reset
    @trace = []
    phase = "setup"
    begin
      state = instance_exec(&setup)
      phase = "contract"
      instance_exec(state, &contract)
      outcome = "PASS"
      reason = nil
    rescue ContractFailure => e
      outcome = phase == "setup" ? "BLOCKED" : "FAIL"
      reason = e.message
    rescue StandardError => e
      outcome = "ERROR"
      reason = e.class.name
    end
    @results << { id: id, title: title, outcome: outcome, phase: phase, reason: reason, http: @trace }
  ensure
    ComparisonHost.reset
  end

  def run
    scenario("AUTH-01", "Missing and invalid bearer") do
      [nil, "invalid"].each { |token| request("GET", "/Users", token: token, expect: 401) }
    end
    scenario("USER-01", "Create and read user") do
      u = user
      assert(request("GET", path("Users", u))["id"] == u["id"], "user ID changed")
    end
    scenario("USER-02", "Deactivate and reactivate", setup: -> { user }) do |u|
      p = path("Users", u)
      [false, true].each do |active|
        patch(p, { op: "replace", path: "active", value: active }, expect: [200, 204])
        doc = request("GET", p)
        assert(doc["active"] == active && doc["id"] == u["id"], "active state or ID mismatch")
      end
    end
    scenario("USER-03", "Filter and duplicate conflict", setup: -> { user }) do |u|
      doc = list("Users", 'userName eq "alice@example.test"')
      assert(doc["totalResults"] == 1 && doc["Resources"].map { |r| r["id"] } == [u["id"]], "matching mismatch")
      request("POST", "/Users", expect: 409, body: { schemas: [USER], userName: u["userName"], active: true })
      assert(list("Users", 'userName eq "alice@example.test"')["totalResults"] == 1, "duplicate persisted")
    end
    scenario("USER-04", "Delete user", setup: -> { user }) do |u|
      p = path("Users", u)
      request("DELETE", p, expect: 204)
      request("GET", p, expect: 404)
    end
    scenario("GROUP-01", "Create, rename, stable ID and delete", setup: -> { group }) do |g|
      p = path("Groups", g)
      patch(p, { op: "replace", path: "displayName", value: "Renamed" }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc["id"] == g["id"] && doc["displayName"] == "Renamed", "group rename mismatch")
      request("DELETE", p, expect: 204)
      request("GET", p, expect: 404)
    end
    scenario("GROUP-02", "Add, repeat add, remove member", setup: -> { [user, group] }) do |(u, g)|
      p = path("Groups", g)
      2.times do
        patch(p, { op: "add", path: "members", value: [{ value: u["id"] }] }, expect: [200, 204])
        assert(members(request("GET", p)) == [u["id"]], "membership or uniqueness mismatch")
      end
      patch(p, { op: "remove", path: "members[value eq #{JSON.generate(u['id'])}]" }, expect: [200, 204])
      assert(members(request("GET", p)).empty?, "member not removed")
    end
    scenario("OKTA-01", "Observed Okta echoed Group ID", setup: -> { group }) do |g|
      p = path("Groups", g)
      patch(p, { op: "replace", value: { id: g["id"], displayName: "Renamed" } }, expect: [200, 204])
      doc = request("GET", p)
      assert(doc["id"] == g["id"] && doc["displayName"] == "Renamed", "echoed ID or rename mismatch")
    end
    scenario("OKTA-02", "Observed Okta member display", setup: -> { [user, group] }) do |(u, g)|
      p = path("Groups", g)
      patch(p, { op: "add", path: "members", value: [{ value: u["id"], display: "Alice" }] }, expect: [200, 204])
      assert(members(request("GET", p)) == [u["id"]], "member display compatibility mismatch")
    end
    scenario("ISO-01", "Same login, different scopes", setup: -> { user }) do |a|
      b = user(token: "b")
      assert(a["id"] != b["id"], "scoped identities collided")
      %w[a b].zip([a, b]).each do |token, u|
        assert(list("Users", 'userName eq "alice@example.test"', token: token)["Resources"].map { |r| r["id"] } == [u["id"]], "foreign user leaked")
      end
    end
    scenario("ISO-02", "Cross-scope user and group GET/PATCH/DELETE", setup: -> { [user, group] }) do |(u, g)|
      [[u, "Users", { op: "replace", path: "active", value: false }],
       [g, "Groups", { op: "replace", path: "displayName", value: "Denied" }]].each do |doc, kind, op|
        p = path(kind, doc)
        request("GET", p, token: "b", expect: 404)
        patch(p, op, token: "b", expect: 404)
        request("DELETE", p, token: "b", expect: 404)
        current = request("GET", p)
        assert(current["id"] == doc["id"] && current[op[:path]] == doc[op[:path]], "foreign mutation changed owner")
      end
    end
    scenario("ISO-03", "Cross-scope group membership denied", setup: -> { [user(token: "b"), group] }) do |(u, g)|
      p = path("Groups", g)
      patch(p, { op: "add", path: "members", value: [{ value: u["id"] }] }, expect: [400, 404])
      assert(members(request("GET", p)).empty?, "foreign member persisted")
    end
    scenario("TX-01", "Multi-operation PATCH rollback", setup: -> { [user(token: "b"), group] }) do |(u, g)|
      p = path("Groups", g)
      patch(p, { op: "replace", path: "displayName", value: "Rollback" },
        { op: "add", path: "members", value: [{ value: u["id"] }] }, expect: [400, 404])
      doc = request("GET", p)
      assert(doc["displayName"] == g["displayName"] && members(doc).empty?, "partial mutation persisted")
    end
    scenario("PAGE-01", "Count zero and scoped metadata", setup: -> { [user, user(name: "bob@example.test"), user(token: "b")] }) do
      doc = list("Users", 'userName co "example.test"', count: 0)
      assert(doc["totalResults"] == 2 && doc["Resources"].empty?, "count-zero mismatch")
    end
    extended_scenarios if ENV["COMPARISON_SUITE"] == "extended"
    parity_scenarios if ENV["COMPARISON_SUITE"] == "parity"
    @results
  end
end

require_relative "extended" if ENV["COMPARISON_SUITE"] == "extended"
require_relative "parity" if ENV["COMPARISON_SUITE"] == "parity"
results = Comparison.new.run
report = { provider: provider, profile: ENV.fetch("COMPARISON_PROFILE", "native"), suite: ENV.fetch("COMPARISON_SUITE", "baseline"), database: ActiveRecord::Base.connection_pool.with_connection { |db| db.adapter_name }, version: ComparisonHost.version, ruby: RUBY_VERSION, rails: Rails.version,
  commit: ENV.fetch("COMPARISON_COMMIT", ENV.fetch("GITHUB_SHA", "local")), scenarios: results }
File.write(ENV.fetch("COMPARISON_OUTPUT"), JSON.pretty_generate(report) + "\n")
puts "#{provider}: #{results.group_by { |r| r[:outcome] }.transform_values(&:length)}"
results.each do |row|
  puts "COMPARISON #{provider} #{row.fetch(:id)} #{row.fetch(:outcome)} #{row[:reason]}"
  puts "TRACE #{provider} #{row.fetch(:id)} #{JSON.generate(row.fetch(:http))}" unless row.fetch(:outcome) == "PASS"
end
# A boot/fixture error is not a measured capability failure.
abort "Comparison infrastructure error" if results.any? { |r| r[:outcome] == "ERROR" }
abort "Comparison baseline unavailable" unless results.find { |r| r[:id] == "USER-01" }[:outcome] == "PASS"
abort "Scimable shared contract failed" if ENV["COMPARISON_REQUIRE_ALL"] == "1" && results.any? { |r| r[:outcome] != "PASS" }
