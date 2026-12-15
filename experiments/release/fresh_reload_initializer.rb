# frozen_string_literal: true

# Test-only mount rebuild. Resolve reloadable constants inside to_prepare,
# and publish a complete frozen pair of mounts rather than changing adapters.
abort "Test environment only" unless Rails.env.test?
Rails.application.config.to_prepare do
  ri = Scimable::RailsIntegration
  scopes = %w[a b].to_h { |key| [key, Scimable::Scope.new(tenant_key: "tenant-#{key}", directory_key: "directory")] }
  auth = Scimable::Authentication.new(verify: ->(token) {
    key = %w[a b].find { |candidate| token == ENV.fetch("SCIMABLE_TEST_TOKEN_#{candidate.upcase}") }
    Scimable::AuthenticatedPrincipal.new(scope: scopes.fetch(key), actor_ref: key) if key
  })
  shared = { authentication: auth, authorize: ->(**) { true }, authorize_discovery: ->(**) { true },
    directory: Scim::Directory, membership: Scim::Membership }
  dedicated = ri.dedicated(**shared, users: Scim::User, groups: Scim::Group)
  embedded = ri.configure(**shared, integration_mode: :embedded, deprovision_guard: ->(**) { true }) do |c|
    options = { id: :scim_id, folded_label: :name_key, ownership: :directory_assignment, delete: :destroy_assignment }
    c.embedded_resource ri::EmbeddedMapping.define(:user, model: Scim::User, **options) { |m|
      m.attribute :userName, maps_to: :user_name
      m.attribute :active, maps_to: :active
    }
    c.embedded_resource ri::EmbeddedMapping.define(:group, model: Scim::Group, **options) { |m|
      m.attribute :displayName, maps_to: :display_name
    }
  end
  Rails.application.config.x.scimable_reload_mounts = {
    dedicated: dedicated.build(mount_path: "/dedicated", route_scope: scopes.fetch("a")),
    embedded: embedded.build(mount_path: "/embedded", route_scope: scopes.fetch("b"))
  }.freeze
end
