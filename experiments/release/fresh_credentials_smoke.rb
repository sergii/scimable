# frozen_string_literal: true

abort "Test environment only" unless Rails.env.test?
require "rack/mock"
require "json"

token = File.readlines(ENV.fetch("SCIMABLE_TEST_TOKEN_FILE")).grep(/^token=/).sole.strip.delete_prefix("token=")
abort "Unexpected token" unless token.bytesize == 43
store = Rails.application.config.x.scimable_credential_store
request = Rack::MockRequest.new(Rails.application)
headers = { "HTTP_AUTHORIZATION" => "Bearer " + token, "CONTENT_TYPE" => "application/scim+json" }
if ENV["SCIMABLE_TEST_REVOKED"] == "1"
  abort "Revoked credential accepted" unless request.get("/scim/v2/Users", **headers).status == 401
  abort "Missing audit evidence" unless Scim::CredentialEvent.order(:id).pluck(:operation) == %w[create revoke]
  puts "FRESH_CREDENTIAL_REVOKE PASS"
else
  principal = store.verifier.call(token)
  abort "Wrong binding" unless principal.scope.tenant_key == "tenant-a" && principal.scope.directory_key == "directory"
  abort "Fingerprint not persisted" unless Scim::ClientCredential.find_by!(fingerprint: store.verifier.fingerprint(token)).purpose == "static_bearer"
  abort "Plaintext persisted" if Scim::ClientCredential.all.any? { |row| row.attributes.values.include?(token) }
  abort "Missing audit" unless Scim::CredentialEvent.pluck(:operation) == ["create"]
  abort "Discovery failed" unless request.get("/scim/v2/ServiceProviderConfig", **headers).status == 200
  user = request.post("/scim/v2/Users", **headers, input: JSON.generate(schemas: [Scimable::Protocol::UserWire::USER], userName: "Credential fixture"))
  abort "Create failed" unless user.status == 201
  abort "Cross scope write" unless Scim::User.where(tenant_key: "tenant-a", user_name: "Credential fixture").count == 1
  puts "FRESH_CREDENTIAL_CREATE PASS"
end
