# frozen_string_literal: true

# This fixture is intentionally test-only. A real host must verify and revoke
# its own credentials and resolve the authorized tenant/directory binding.
abort "Test environment only" unless Rails.env.test?
require "digest"
require "active_support/security_utils"

scopes = %w[a b].to_h do |key|
  [key, Scimable::Scope.new(tenant_key: "tenant-#{key}", directory_key: "directory")]
end
digests = scopes.keys.to_h do |key|
  token = ENV.fetch("SCIMABLE_TEST_TOKEN_#{key.upcase}")
  abort "Expected a synthetic high-entropy token" unless token.bytesize >= 32
  [key, Digest::SHA256.digest(token)]
end
abort "Tokens must be distinct" unless digests.values.uniq.size == 2
auth = Scimable::Authentication.new(verify: ->(token) {
  supplied = Digest::SHA256.digest(token)
  keys = digests.filter_map { |key, digest| key if ActiveSupport::SecurityUtils.secure_compare(supplied, digest) }
  if keys.one?
    key = keys.first
    Scimable::AuthenticatedPrincipal.new(scope: scopes.fetch(key), actor_ref: key, compatibility_profile: :strict_rfc)
  end
})
policy = ->(principal:, scope:, resource_type:, operation:, **) {
  scopes[principal.actor_ref].equal?(scope) &&
    %i[users groups].include?(resource_type) &&
    %i[list fetch create replace patch remove].include?(operation)
}
config = Scimable::RailsIntegration.configure(authentication: auth,
  authorize: policy, authorize_discovery: ->(principal:) { scopes[principal.actor_ref].equal?(principal.scope) },
  directory: ScimDirectory, membership: ScimMembership) do |c|
  c.resource :users, model: ScimUser, label: :user_name, folded_label: :name_key, active: :active
  c.resource :groups, model: ScimGroup, label: :display_name, folded_label: :name_key
end
app = config.build(mount_path: "/scim/v2")
Rails.application.config.x.scimable = config
Rails.application.routes.draw { mount app, at: "/scim/v2" }
