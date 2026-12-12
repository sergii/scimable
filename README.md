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

Users and direct Groups, native schema discovery, bounded filter/PATCH and index pagination. Optional Rails Engine, generators, scoped ActiveRecord storage and a CRMable reference application. Opt-in conditional writes (ETags), mapped sorting and forward cursor pagination; experimental Bulk with bounded manager cycles. Optional credential verification, metadata audit, outbox contract and enrolled-request replay. The host owns credentials, policy, persistence guarantees and delivery infrastructure.

See [protocol coverage](docs/roadmap/protocol-coverage.json) for limits and [release gates](docs/roadmap/release-gates.yml) for outstanding evidence. No universal RFC conformance, nested groups, live IdP certification or production readiness is claimed. All five implementation batches are merged; release approval is separate.

## Development

```sh
bundle install
bundle exec rake test
```

[Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

For imported development bundles, verify the artifact manifest and run `ruby script/verify-offline-locks ARTIFACT_DIRECTORY` against the trusted checkout before installing gems. See the [release preparation checklist](docs/security/release-preparation.md) for advisory checks and remaining publication gates.
