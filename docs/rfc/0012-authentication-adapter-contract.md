# RFC 0012: Host authentication boundary

Status: Proposed local experiment; not a public API commitment.

## Contract

The host provides a callable `verify` receiving an extracted opaque SCIM bearer credential. It verifies the credential, including expiry, revocation, audience, issuer or other host-specific constraints as applicable, and returns an exact `Scimable::AuthenticatedPrincipal` (authenticated `Scope` and a safe opaque `actor_ref`) or nil. Scimable rejects malformed bearer strings before invoking the verifier, accepts only that principal type, and returns a generic `Unauthorized` for rejected credentials. The core does not issue, rotate, persist, introspect or cache credentials. A verifier infrastructure failure propagates rather than being silently classified as an invalid token. Host transport must map these failures without exposing secrets.

The principal is immutable and does not contain the credential. The actor reference identifies the authenticated integration principal, not necessarily an end user. Its format is compatible with `Scimable::Event`; the host must ensure identifiers do not contain personal data or secrets. Format validation alone cannot establish this. The host owns how a credential is bound to one tenant and directory. It must never select a scope using an untrusted resource payload, query parameter or unverified token claim.

```ruby
authentication = Scimable::Authentication.new(verify: credential_verifier)
principal = authentication.call(extracted_bearer_token)
```

`Authentication#resolve_scope` is a compatibility bridge for the current dispatcher. Existing `Provisioning.new(resolve_scope:, authorize:, adapter:)` remains unchanged. The bridge does not carry actor metadata into the dispatcher; actor-aware authorization and event wiring need a separately reviewed contract. Authentication alone does not grant authorization. The host must provide an explicit authorization decision for every operation.

## Scope and limits

This draft covers extracted SCIM bearer strings, not raw Authorization headers, arbitrary authentication protocols, HTTP error mapping or credential size limits. The syntactic check uses the bearer-token character grammar; actual credential verification always belongs to the host. No real Doorkeeper, Devise, Rodauth or external service integration has been implemented or verified. No caching is performed by Scimable; a host verifier's caching/revocation policy is its responsibility. The tests use synthetic credentials and do not demonstrate a production provider's security. Provider adapters and transport integration remain separate experiments. No HTTP routes, dependencies, database schemas or remote repository changes are authorized by this RFC.
