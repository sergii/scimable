# frozen_string_literal: true

abort "Test environment only" unless Rails.env.test?
require "scimable/rails/credential_store"

scopes = %w[a b].to_h do |name|
  [name, Scimable::Scope.new(tenant_key: "tenant-" + name, directory_key: "directory")]
end
profiles = Scimable::Enterprise::DirectoryProfiles.new(scopes.values.map { |scope| [scope, :strict_rfc] })
store = Scimable::RailsIntegration::CredentialStore.new(directory: Scim::Directory,
  client: Scim::ProvisioningClient, credential: Scim::ClientCredential, event: Scim::CredentialEvent,
  key: ENV.fetch("SCIMABLE_TEST_HMAC"), key_version: "v1", profiles: profiles,
  authorize: ->(operator_ref:, **) { operator_ref == "synthetic-operator" })
Rails.application.config.x.scimable_credential_store = store
Rails.application.config.x.scimable_credential_operator = ->(**) { "synthetic-operator" }
config = Scimable::RailsIntegration.dedicated(authentication: Scimable::Authentication.new(verify: store.verifier),
  authorize: ->(principal:, scope:, **) { principal.scope.equal?(scope) },
  authorize_discovery: ->(principal:) { scopes.values.any? { |s| s.tenant_key == principal.scope.tenant_key && s.directory_key == principal.scope.directory_key } },
  directory: Scim::Directory, membership: Scim::Membership, users: Scim::User, groups: Scim::Group)
app = config.build(mount_path: "/scim/v2")
Rails.application.config.x.scimable = config
Rails.application.routes.draw { mount app, at: "/scim/v2" }
