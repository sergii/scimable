# Batch 4: Enterprise & Verification

Baseline: merged Batch 3 `795c96e228711db68693d46b111ecd0e4b04c5a2`, tree `d18740f386fed35df247a19fbac73dbdc45dd2a7`. One bounded implementation pass. No token issuance, automatic account linking, ETags, Bulk, cursor pagination, distributed transactions or new mandatory infrastructure dependencies.

| ID | Acceptance | Evidence boundary |
|---|---|---|
| AC01 | Opaque credential expiry, overlapping rotation, revocation | Keyed fingerprint and current host lookup; local record tests |
| AC02 | JWT access token verification | Bounded RS256 RFC 9068-style profile; real OpenSSL signature tests and malformed inputs |
| AC03 | Trusted JWKS and issuer/client binding | Configured issuer/audience, bounded expiring key set, exact verified issuer/client/subject binding; host fetch/cache lifecycle |
| AC04 | No automatic identity linking | Scoped uniqueness conflict (409), no host account linking; real Rails reference DB |
| AC05 | Mass-deprovision protection | Directory budget on User delete and final true-to-false transition inside Rails storage unit of work |
| AC06 | Rate limiting | Bounded synchronized process-local budget, authenticated directory denial 429; host shared store required across workers |
| AC07 | IP allowlist | Explicit CIDRs and trusted peer; spoofed forwarding header ignored |
| AC08 | Directory-pinned provider profiles | Immutable trusted profile registry, verified mapping, no token/header override |
| AC09 | Versioned provider fixtures | Synthetic known deviation cases, not live Entra/Okta |
| AC10 | Structured provisioning events | Existing immutable Event vocabulary plus journal hook |
| AC11 | Optional OpenTelemetry integration | Real Ruby SDK 1.10.0 and in-memory exporter; source and installed-gem tests |
| AC12 | Metadata-only mandatory audit | HMAC pseudonymized references, same transaction, response serialization first; rollback |
| AC13 | Transactional outbox contract | Optional same-transaction writer using stable event ID; existing SQLite leased relay fixtures; no general production relay |
| AC14 | Differential HTTP testing | Scimitar 2.15.0 and Scimable synthetic hosts: ten common User lifecycle requests, normalized result comparison; not exhaustive |
| AC15 | Property, mutation, fuzz testing | Seeded 500 budget operations, 300 malformed JWTs and eight targeted negative controls; not a comprehensive mutation score |
| AC16 | Quint verification, regression, package, checkpoint | Quint 0.35.0 / Apalache 0.62.4: three budget invariants at depth 5, negative control detected; regression/package/replay recorded |

All status labels apply only to the defined local reference contract. Live providers, independent security review and production release gates remain open. No general RFC or security certification.

## Trust and deployment boundaries

- `require "scimable/enterprise"` is explicit; core loads no new dependency. Ruby's OpenSSL is required for the opt-in helpers. No remote key fetch, key discovery from a JWT, refresh token support, symmetric JWT algorithms or automatic claim mapping. A trusted host obtains issuer-specific JWKS over validated HTTPS, supplies an expiring snapshot, and controls revocation/replacement. For JWT authorization the binding callback must check revocation and exact `(issuer, client_id, subject, token_id)` as appropriate to its registered client policy; it is not an IdP or general-purpose JOSE library. See RFC 8725 and RFC 9068.
- Opaque tokens must be high-entropy host-issued secrets; only keyed fingerprints are stored. Use a secret manager for the HMAC key, bounded validity windows and durable atomic host records. A record with any non-null revocation marker is rejected. Do not cache positive credentials past revocation. Neither helper can revoke work already authenticated and in flight.
- Use one authoritative directory-profile registry across all credentials. Strictly verified clients only; do not use token-provided tenant/profile, User-Agent or forwarding headers. A separate edge limiter is needed before costly authentication. `RateLimitedAuthentication` counts successful credential verifications (root search can verify more than once), not unique HTTP requests. Its 429 response is conservative; no exact Retry-After promise.
- `Budget` is a bounded per-process fixed window. It counts attempts even when a transaction subsequently aborts. It is not a durable global quota. Use a shared atomic `consume(scope:, actor_ref: nil)` implementation for multiple workers, and define window/thresholds with the host. `DeprovisionGuard` covers deletion of Users and final true-to-false User changes through the opt-in Rails adapter, not direct host writes, Group removal, session revocation or bulk operations. It deliberately does not charge an already inactive User's repeated deactivation. No automatic account recovery/linking.
- `MutationJournal` requires an actual synchronous outer transaction. It writes the already-serialized response's metadata, not the body, before commit. A false or failed writer causes rollback. The event's committed classification is valid only after durable commit; writer must not publish or send messages before commit. The callback's true result alone is not proof of persistence. Both writers must use the mutation's actual database connection. Scope/actor/resource references are keyed pseudonyms, not anonymous. Journal records successful mutations (including no-op updates), not all denied/failed requests or read events. Configure separate host security logging and correlation if needed. The correlation ID is journal-local. Optional outbox writer stores the same event ID; use the existing reference lease/retry tests as a contract, not a production relay guarantee.
- `Telemetry` creates one detached span using the host tracer's `start_span`, `set_attribute`, and `finish` API. It reports only HTTP status, no names, IDs, headers, raw URL, body or exception message. SDK initialization, parent-context propagation, exporters, telemetry pipeline and data governance are host-owned; local SDK 1.10.0 in-memory export verified. Exporter errors do not affect SCIM responses.
- New Rails adapter still has no RLS. No new token issuance, runtime network requests, mandatory gem dependencies or product workflow changes in this batch. Independent security review is required before use in production.

## Local verification

Run `script/test-batch4` with the verified offline gems and disposable DB configuration required by `script/test-batch3`. It runs the frozen Batch 3 suite, the new enterprise suites, both DB guard checks, differential HTTP checks, targeted mutants and installed-gem checks. Run `script/test-batch4-evidence` with pinned offline Quint/Apalache and the five test-only Ruby OpenTelemetry gems pinned in `experiments/batch4/telemetry_sdk_test.rb`. It checks real SDK spans, typechecks the budget model, verifies three properties at depth 5 and detects a budget mutant. These are bounded model checks, not proofs of Ruby or storage implementation correctness.
