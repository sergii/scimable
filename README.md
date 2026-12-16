# Scimable

SCIM provisioning for Ruby and Rack. Your application owns identity, policy, storage and transactions.

**Unpublished alpha.** Ruby 4.0+; tested with Rails 8.1. Real Okta user/group lifecycle verified in a dedicated lab; Entra live acceptance and independent production security review remain open.

## Quickstart

In your Gemfile, use a trusted local checkout:

```ruby
gem "scimable", path: "../scimable"
```

For Rails with dedicated SCIM tables, follow the [Rails quickstart](docs/integration/rails.md#optional-rails-81-integration-batch-3). The install generator creates models and a migration, but no default credentials or public routes. For an experimental managed bearer flow, see [Okta sandbox quickstart](docs/integration/rails.md#okta-sandbox-quickstart-managed-bearer).

For existing directory-owned ActiveRecord records, use [explicit Embedded integration](docs/integration/rails.md#embedded-integration-explicit-opt-in). It supports mapped columns without installing duplicate dedicated tables. Shared login ownership and automatic identity linking are not supported.

For a custom Rack host, mount an endpoint using host-owned callables:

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

See the [protocol coverage](https://github.com/sergii/scimable/blob/main/docs/roadmap/protocol-coverage.json) for limits, [acceptance evidence](https://github.com/sergii/scimable/blob/main/docs/roadmap/r5-release-readiness.md) and [release gates](https://github.com/sergii/scimable/blob/main/docs/roadmap/release-gates.yml) for outstanding evidence. No universal RFC conformance, nested groups, live IdP certification or production readiness is claimed. All five implementation batches and cumulative R6 A-D patches are merged. See [R6 closeout](docs/roadmap/r6-closeout.md) for bounded implementation and remaining gates; release approval is separate.

## Development

```sh
bundle install
bundle exec rake test
```

[Security](SECURITY.md) · [Changelog](CHANGELOG.md) · [MIT](LICENSE)

For imported development bundles, verify the artifact manifest and run `ruby script/verify-offline-locks ARTIFACT_DIRECTORY` against the trusted checkout before installing gems. See the [release preparation checklist](https://github.com/sergii/scimable/blob/main/docs/security/release-preparation.md) for advisory checks and remaining publication gates.
