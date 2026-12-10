# Doorkeeper credential verifier (draft host integration)

The example belongs to CRMable, not Scimable. It relies on Doorkeeper's `by_token` and `acceptable?` APIs rather than implementing token storage, expiry or revocation. Reference: https://github.com/doorkeeper-gem/doorkeeper/blob/main/lib/doorkeeper/models/access_token_mixin.rb . Target stable version for the next real test: 5.9.10 (https://rubygems.org/gems/doorkeeper/versions/5.9.10). The actual gem is absent from the offline bundle and could not be downloaded in this environment; the unit tests use protocol doubles, not real Doorkeeper models. Exact version behavior remains unverified.

Illustrative wiring in a future Rails host (not executable without the host models and migrations):

```ruby
verifier = Identity::DoorkeeperCredentialVerifier.new(
  access_tokens: Doorkeeper.config.access_token_model,
  resolve_principal: ->(token) {
    integration = DirectoryIntegration.find_by(
      oauth_application_id: token.application_id, enabled: true
    )
    next unless integration

    Scimable::AuthenticatedPrincipal.new(
      scope: Scimable::Scope.new(
        tenant_key: integration.organization_id.to_s,
        directory_key: integration.directory_id.to_s
      ),
      actor_ref: "integration:#{integration.id}"
    )
  }
)
authentication = Scimable::Authentication.new(verify: verifier)
```

For this example the host provisions one dedicated confidential OAuth application per directory, enforces a unique binding and never reassigns an application to another directory while credentials can remain valid. It must restrict issuance to the intended machine grant, enforce audience/resource restrictions as applicable, reject disabled applications/directories, and implement scope-specific operation authorization separately. A nil resource owner is not proof of grant type or audience. The code above is illustrative only: the resolver must implement those checks according to the real host schema and deployment. No token or actor reference should be logged if it contains secrets or personal data. Rechecking every request does not eliminate in-flight revocation races.

`bundle exec ruby -Ilib examples/crmable/identity/doorkeeper_credential_verifier_test.rb` exercises the boundary using a synthetic token model. A real acceptance suite must install the pinned gem, configure its real models and migrations, issue a client-credentials token, test hashed lookup, expiry/revocation/rotation, scope and application bindings, and exercise HTTP 401/403/5xx handling. No such test has run yet. Scimable's runtime dependencies, production routes, and public configuration API remain unchanged.
