# RFC 0041: Directory-bound credential lifecycle and token issuance

Status: proposed, 2026-12-15. No runtime behavior, migration or public API introduced by this RFC.
Baseline: `29353e07718a34ac7ff0ebc68ab1d9a719a5fc88`. Related ADR 0017/0018/0020/0021/0022, RFC 0040, [R7 roadmap](../roadmap/r7-review-driven-improvements.md).

## Motivation

Current Authentication delegates bearer verification; Enterprise::OpaqueCredentials fingerprints secrets and requires fresh durable lookup with expiry/revocation; DirectoryProfiles maps trusted scope. JwtAccess is an inbound RFC 9068 RS256 access-token verifier, not an assertion-exchange server. Reuse these contracts. Add an opt-in, host-integrated lifecycle and issuance surface without requiring Rails or turning core into a general OAuth provider. CRMable is the reference integration. Existing host-owned verifiers remain valid.

## Logical model (not an approved migration)

| Record | Contract |
|---|---|
| Directory | Existing trusted tenant/directory scope and compatibility profile; explicit permitted authentication policy. |
| ProvisioningClient | Stable public client identifier, exact directory FK, actor reference, allowed grants/scope, status, disabled_at; no global shared login or user identity. |
| ClientCredential | ID, client FK, purpose (static bearer, OAuth client secret, optional Basic secret), keyed fingerprint and key version, created/not_before/expires/revoked timestamps. Multiple active credentials with explicit overlap and individually revocable IDs. |
| AccessToken | Opaque high-entropy secret fingerprint, client FK, issuer credential or federation binding lineage, audience/resource, scope, issued/not_before/expires/revoked timestamps. No raw secret stored; distinguish issuance credentials from resource access tokens. |
| FederationBinding | Client FK, trusted issuer, expected audience, authorized party, external tenant/identity binding, preconfigured JWKS authority and status. No bearer-controlled key URL or discovery. |

Names and table layout are proposed. Alpha can implement only Directory/ProvisioningClient/ClientCredential, but reserve purpose, identifiers, lineage and revocation semantics for later additive migrations. One lifecycle service and scoped repository contract, not one table overloaded for every token type. Enforce scope with composite FKs where supported; global public client/credential lookup IDs are routing hints only, never authorization. Resolve directory and profile from verified durable binding. No tenant/directory selection from request body/header. Reject conflicts at mount construction. Directory-bound routes may establish expected scope from trusted config.

## Authentication strategy vs wire scheme

- Static bearer and issued opaque OAuth access token both use the Bearer wire scheme but distinct purposes and allowed validation policies. Existing external JWT verification is another bearer validation strategy; no attempt-every-verifier fallback. Explicit credential namespace or configured route selects a single verifier; reject ambiguous configuration.
- OAuth client authentication at token endpoint is distinct from SCIM HTTP Basic. Basic client authentication for an OAuth grant does not turn on Basic at the SCIM resource endpoint.
- Optional SCIM Basic for compatible providers (e.g. Okta/legacy) requires explicit directory policy and one generated high-entropy secret. A public username identifies a candidate client only; check configured purpose/policy before secret verification; return uniform unauthenticated error for unknown or disallowed client. For bearer lookup with no public identifier, authenticate the candidate fingerprint then enforce trusted scope and purpose before dispatch. Do not claim unauthenticated global routes know directory in advance.
- Bind strategy per directory/client; no automatic fallback or credential reuse across types. Prefer a single SCIM authentication policy per mount/directory. Migration between strategies is an explicit audited admin action, not downgrade on failure.
- TLS at trusted ingress, strict header/form parsing, bounded sizes, duplicate rejection, no user-controlled forwarded headers for TLS or rate keys. Basic uses strict Base64 and first colon separator; generated ASCII usernames and secrets can be restricted to colon-free values. No human passwords. Do not log secrets, assertions, Authorization or form bodies. Uniform errors and metadata-only audit. Shared throttling for unauthenticated attempts with bounded keys and trusted ingress IP; existing process-local budget is not distributed protection.

## Lifecycle and persistence

Generate secrets with cryptographic randomness (>=256 bits), display once via explicit trusted CLI/API, persist only purpose-separated keyed HMAC-SHA256 fingerprint, public lookup identifier and key version. Use indexed lookup and constant-time comparison where comparing presented fingerprints; no bcrypt requirement for uniformly random secrets. Host protects HMAC keys separately, supports controlled rotation and fail-closed unknown key versions. Never serialize raw secrets, even on errors.

Create requires existing directory and authorized operator, no automatic directory/user creation. Revoke by public credential ID with exact scope; reject cross-directory requests and use current durable state on each resource request. Rotation creates new credential in transaction while old one remains valid within bounded explicit grace or until revoked. Never resurrect revoked credentials. Client/directory disable invalidates all associated access tokens immediately on next authorization; individual secret revoke prevents further issuance and, by default, invalidates derived tokens through lineage check (document optional alternative only after risk review). Expiry must prevent new issuance; minted tokens cannot exceed client policy or configured validity. Make issue/revoke/rotate race-safe under scoped lock or equivalent transaction. Define lost response/retry behavior: do not recover plaintext, issue new credential and revoke orphan explicitly. Audit event IDs and safe actor refs only.

## Alpha CLI (proposed)

    bin/rails generate scimable:install
    bin/rails db:migrate
    bin/rails scimable:credentials:create TENANT=42 DIRECTORY=okta
    bin/rails scimable:credentials:revoke TENANT=42 DIRECTORY=okta CREDENTIAL_ID=...
    bin/rails scimable:doctor

Explicit host authorization, configuration, finite lifetime, scoped current lookup, one-time output to protected operator context; no production auto-seeding. Later list (metadata only) and rotate (overlap, explicit revoke). Existing generator/low-level verifier continue to work. No hidden mixin callbacks.

## Post-alpha OAuth client credentials

Host may provide an external authorization server or opt-in mount a narrowly scoped token issuer with host persistence. Example path /oauth/token, independent of SCIM route namespace. Accept POST application/x-www-form-urlencoded with bounded body and exact configured grant/client authentication method. Reject repeated or conflicting authentication and unsupported grants/scope. No refresh tokens, authorization code, password grants, dynamic registration, general-purpose user login or JWT signing requirement. Return OAuth JSON token/error semantics, no-store and no-cache; short-lived opaque bearer scoped solely to this directory's SCIM endpoint. Host TLS and explicit authorization required. Validate current credential/client/directory in issuance transaction. A third-party OAuth server adapter must enforce equivalent binding and revocation; don't build a second full Doorkeeper.

For the Entra Gallery profile, customer-specific client ID and secret; 1-3 year secret validity, overlapping secrets or independent replacement client, access lifetime 60 minutes-6 hours (propose 60 min default). These are Gallery-specific limits, not universal alpha defaults.

## Post-alpha workload identity federation

Separate assertion verification from inbound RFC 9068 JwtAccess. Microsoft WIF presents a JWT client assertion to the token issuer. Its documented wire format is the client_credentials grant with RFC 7523 section 2.2 client authentication, not a separate JWT bearer authorization grant:

    grant_type=client_credentials
    &client_id=<local provisioning client ID>
    &client_assertion_type=urn:ietf:params:oauth:client-assertion-type:jwt-bearer
    &client_assertion=<Entra-issued signed JWT>

Bind the selected local client to verified issuer, audience, authorized party (azp), external tenant/identity and time claims. Microsoft documents a tenant-specific v2 issuer, matching tid, iat/nbf/exp, and uti for replay detection. Do not use sub alone to distinguish integrations in one tenant. The expected audience identifies the configured workload identity, not automatically the token endpoint URL. Use 1-6 hour issued token lifetime for this profile. Do not reuse an access-token typ/client_id/jti contract blindly. Exact claim and replay policy must follow provider fixtures; bounded assertion replay handling and rate limits, no token mint from unverified claims. Pin issuer/JWKS authority and allowed algorithms per trusted profile. Out-of-request-path refresh/cache with bounded network/time/body/key count, no arbitrary redirects or attacker-controlled fetch URL, expiry and key rotation, controlled unknown-kid refresh and fail-closed stale snapshots. No alg=none, symmetric/asymmetric confusion, or fallback from failed assertion to secret authentication. Start with algorithms verified against Microsoft profile; ES256 only with confirmed need and negative tests. Reuse opaque access token issuance and current durable verification. No claim of live Entra support until tested.

## Verification gates

- Pure core contract, frozen configuration and backwards-compatible bearer verification.
- SQLite/PostgreSQL migrations, composite scope, duplicate/foreign binding failures, reload, transactional race and rollback; CLI output and log redaction negative tests; installed gem fresh Rails.
- Wrong scheme/purpose, unknown client, foreign directory, expired/revoked/disabled, identical error shape, no fallback, multiple active credentials and bounded grace, immediate revocation of derived tokens, concurrency at issuance/revoke.
- Later token endpoint: strict grant/request validation, expiry, scope/audience, no secret leakage, shared budget and no replay escalation, OAuth error shape; WIF wrong issuer/audience/azp/tenant/key/alg, expired assertions, stale keys, rotation, controlled network failure.
- Reference CRMable lifecycle and actual Okta/Entra non-gallery tests; live Gallery validation and throughput measured separately. Microsoft Gallery requires per-tenant sustained capacity (25 requests/sec), schema discovery, real non-gallery tests and app-specific ISV onboarding evidence. No Gallery certification claim from this RFC.
- Threat model update, mutation tests, dependency audit, exact-candidate preflight and PR CI; independent production review remains open.

## References

- https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/app-gallery-user-provisioning-requirements
- https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/validate-user-provisioning-app-gallery
- https://github.com/AzureAD/SCIMReferenceCode/blob/master/Workload-Identity-Federation-for-SCIM-Provisioning.md
- RFC 6749, 6750, 7523, 9068; RFC 7643/7644 for SCIM.
