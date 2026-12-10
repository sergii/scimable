# Scimable

SCIM provisioning for Ruby and Rack. Your application owns identity, policy, storage and transactions.

**Unpublished alpha.** Ruby 4.0+; tested with Rails 8.1. Not certified for real Okta or Entra directories.

## Quickstart

In your Gemfile, use a trusted local checkout:

```ruby
gem "scimable", path: "../scimable"
```

Mount an endpoint in Rails using host-owned callables:

```ruby
require "scimable/rack"

authentication = Scimable::Authentication.new(verify: credential_verifier)
users = Scimable::Rack::UsersEndpoint.new(
  authentication: authentication,
  authorize: user_policy,
  adapter: user_adapter
)

Rails.application.routes.draw do
  mount users, at: "/scim/v2/Users"
end
```

The verifier returns a trusted `AuthenticatedPrincipal` or nil. The policy must explicitly allow the operation. The adapter returns scoped snapshots or a `ListResult`.

See the [integration guide](docs/integration/rails.md) for Groups, Discovery, adapter signatures and security requirements.

## Scope

Users and direct Groups, bounded PATCH and equality filters, adapter-side pagination, optional profile and Enterprise attributes. No models, migrations, credential issuance or automatic audit delivery. No full SCIM grammar, bulk, nested groups or ETags.

## Development

```sh
bundle install
bundle exec rake test
```

[Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

For imported development bundles, verify the artifact manifest and run `ruby script/verify-offline-locks ARTIFACT_DIRECTORY` against the trusted checkout before installing gems. See the [release preparation checklist](docs/security/release-preparation.md) for advisory checks and remaining publication gates.
