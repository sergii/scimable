# Scimable

Storage-neutral SCIM provisioning for Ruby, with explicitly mounted Users,
Groups and Discovery Rack endpoints (including Rails). Your application owns
identity, authorization, persistence, audit and transaction semantics.

**Status: unpublished alpha candidate (`0.0.1.alpha1`).** Locally exercised on
Ruby 4.0.10 and Rails 8.1.4.1. This is not a production-ready or certified SCIM
server. Actual provider acceptance and production persistence are unverified.

## Installation

Requires Ruby 4.0 or newer. Development and CI target Ruby 4.0 only until
the core API is stable; support for older Ruby versions is deferred. Build
from a trusted source checkout, then install locally with JSON 3.2+ available. This candidate has not been published by this work.

```sh
gem build scimable.gemspec
gem install --local scimable-0.0.1.alpha1.gem
```

Core usage starts with `require "scimable"`. For Rack hosts, add the locally
available candidate to your Gemfile (`gem "scimable", "0.0.1.alpha1"`) and
explicitly `require "scimable/rack"`. The host supplies the Rack server.
`require "scimable/rails"` remains a compatibility entry point.
See the [Rails integration guide](docs/integration/rails.md) for the verified
mount example, collaborator signatures, snapshots, optional attributes and
smoke tests. Do not expose provisioning routes before verifying host security.

## Scope

- Scoped authentication and explicit authorization, delegated credential verification.
- Users and direct group membership operations, bounded adapter-side filtering and pagination.
- Opt-in external identifiers, profiles, Enterprise attributes and read-only group projection.
- Configuration-derived discovery and reusable group adapter contract tests.
- Versioned event vocabulary, with persistence and delivery left to the host.

No models, migrations, OAuth server, audit tables or background workers are
installed. Scimable declares JSON 3.2 or newer within the 3.x series as its only
runtime gem dependency; the mounted transport uses the host's Rack runtime.
General SCIM filter and PATCH grammar, bulk operations, nested groups, ETags
and password synchronization
are not implemented. See the integration guide for limitations.

## Development and security

Run `bundle exec rake test` for core and standalone Rack tests on Ruby 4.0.
Rails acceptance and CRMable experiments are separate suites, not production
implementations. See
[SECURITY.md](SECURITY.md) for trust boundaries and release gates and
[CHANGELOG.md](CHANGELOG.md) for changes.

## License

[MIT](LICENSE).
