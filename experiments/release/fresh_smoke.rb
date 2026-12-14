# frozen_string_literal: true

require "rack/mock"
require "json"
abort "Test environment only" unless Rails.env.test?
expected = File.realpath(ENV.fetch("SCIMABLE_INSTALLED_ROOT"))
loaded = File.realpath(Gem.loaded_specs.fetch("scimable").full_gem_path)
abort "Wrong gem source" unless loaded == expected
abort "Scimable source checkout on load path" if $LOAD_PATH.any? { |path| File.expand_path(path).start_with?(ENV.fetch("SCIMABLE_CHECKOUT") + "/") }

%w[a b].each { |key| Scim::Directory.create!(tenant_key: "tenant-#{key}", directory_key: "directory") }
http = Rack::MockRequest.new(Rails.application)
user = "urn:ietf:params:scim:schemas:core:2.0:User"
group = "urn:ietf:params:scim:schemas:core:2.0:Group"
patch = "urn:ietf:params:scim:api:messages:2.0:PatchOp"

def call(http, verb, path, expect:, token: "a", body: nil)
  headers = { "CONTENT_TYPE" => "application/scim+json", "HTTP_ACCEPT" => "application/scim+json", input: body ? JSON.generate(body) : "" }
  headers["HTTP_AUTHORIZATION"] = "Bearer #{ENV.fetch("SCIMABLE_TEST_TOKEN_#{token.upcase}")}" if token
  result = http.request(verb, "/scim/v2#{path}", headers)
  abort "#{verb} #{path}: expected #{expect}, got #{result.status}" unless result.status == expect
  return nil if expect == 204 && result.body.empty?
  JSON.parse(result.body)
end

call(http, "GET", "/Users", token: nil, expect: 401)
call(http, "GET", "/ServiceProviderConfig", expect: 200)
u = call(http, "POST", "/Users", expect: 201, body: { schemas: [user], userName: "first@example.test", active: true })
id = u.fetch("id")
abort "Missing active" unless u["active"] == true
call(http, "GET", "/Users/#{id}", token: "b", expect: 404)
other = call(http, "POST", "/Users", token: "b", expect: 201, body: { schemas: [user], userName: "first@example.test", active: true })
abort "Scoped IDs collided" if id == other.fetch("id")
call(http, "POST", "/Users", expect: 409, body: { schemas: [user], userName: "first@example.test", active: true })
g = call(http, "POST", "/Groups", expect: 201, body: { schemas: [group], displayName: "Engineering", members: [{ value: id }] })
gid = g.fetch("id")
call(http, "PATCH", "/Groups/#{gid}", expect: 400, body: { schemas: [patch], Operations: [{ op: "add", path: "members", value: [{ value: other.fetch("id") }] }] })
abort "Cross-scope membership persisted" unless call(http, "GET", "/Groups/#{gid}", expect: 200).fetch("members").map { |m| m.fetch("value") } == [id]
call(http, "PATCH", "/Users/#{id}", expect: 200, body: { schemas: [patch], Operations: [{ op: "replace", path: "active", value: false }] })
abort "Deactivation missing" unless call(http, "GET", "/Users/#{id}", expect: 200)["active"] == false
call(http, "DELETE", "/Users/#{id}", expect: 204)
call(http, "GET", "/Users/#{id}", expect: 404)
abort "Dangling group member" unless call(http, "GET", "/Groups/#{gid}", expect: 200).fetch("members").empty?
call(http, "DELETE", "/Groups/#{gid}", expect: 204)
call(http, "DELETE", "/Users/#{other.fetch('id')}", token: "b", expect: 204)
abort "Cleanup failed" unless Scim::User.count.zero? && Scim::Group.count.zero? && Scim::Membership.count.zero?
puts "FRESH_RAILS_ACCEPTANCE PASS: installed gem, auth, discovery, two scopes, CRUD, rollback, membership cleanup"
