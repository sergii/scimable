# frozen_string_literal: true

require "rack/mock"
require "json"
abort "Expected reloading" unless Rails.application.config.reloading_enabled?
http = Rack::MockRequest.new(Rails.application)
schema = "urn:ietf:params:scim:schemas:core:2.0:User"
def call(http, mode, method, path, token:, expected:, body: nil)
  res = http.request(method, "/#{mode}#{path}", "CONTENT_TYPE" => "application/scim+json",
    "HTTP_AUTHORIZATION" => "Bearer #{ENV.fetch("SCIMABLE_TEST_TOKEN_#{token.upcase}")}",
    input: body ? JSON.generate(body) : "")
  abort "Reload contract #{mode} #{method}: #{res.status} != #{expected}" unless res.status == expected
  JSON.parse(res.body) unless res.body.empty?
end
old_model = Scim::User
old_mounts = Rails.application.config.x.scimable_reload_mounts
ids = %w[dedicated embedded].zip(%w[a b]).to_h do |mode, token|
  doc = call(http, mode, "POST", "/Users", token: token, expected: 201, body: { schemas: [schema], userName: "reload", active: true })
  [mode, doc.fetch("id")]
end
2.times do
  Rails.application.reloader.reload!
  abort "Model class was not reloaded" if old_model.equal?(Scim::User)
  mounts = Rails.application.config.x.scimable_reload_mounts
  abort "Mount not rebuilt" if %i[dedicated embedded].any? { |mode| mounts.fetch(mode).equal?(old_mounts.fetch(mode)) }
  %w[dedicated embedded].zip(%w[a b], %w[b a]).each do |mode, token, foreign|
    doc = call(http, mode, "GET", "/Users/#{ids.fetch(mode)}", token: token, expected: 200)
    abort "Identity changed" unless doc.fetch("id") == ids.fetch(mode)
    call(http, mode, "GET", "/Users", token: foreign, expected: 403)
  end
  old_model, old_mounts = Scim::User, mounts
end
puts "FRESH_RAILS_RELOAD PASS: actual model class replacement, both mount rebuilds, stable IDs, scope binding"
