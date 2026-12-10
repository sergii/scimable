# Batch 1: Foundation & Security

Base: `f021cb7758369881a14cc364d496a9314f33ad82`. This is the first increment of the proposed five-batch roadmap, not a release declaration.

| Workstream | Existing evidence / remaining gate |
| --- | --- |
| Architecture and packaging | Rack endpoints and host contracts exist. Add a unified Rack application and ADR. Preserve the existing Rails compatibility alias until an explicit migration is designed. |
| Public contracts | Native snapshots, immutable scope, bounded list query, explicit policy and adapter already exist. Review stability before release. |
| Tenant and directory isolation | Synthetic tests and PostgreSQL RLS reference acceptance exist. Production-like CRMable and actual credential binding remain unverified. |
| Atomicity and retries | PostgreSQL reference tests cover rollback and selected concurrent writes. Host transaction boundary and response serialization failure after commit remain open. |
| Credential lifecycle | Authentication verifier contract exists; real expiry, revocation and directory binding require host acceptance. |
| Supply chain and review | Locked dependencies and artifact hashes exist. Dependency advisory review, release trust and independent security review remain open. |
| Publication | Unpublished alpha. No publishing until documented gates and separate release decision. |

## Current increment

Add a unified Rack application and routing/security regression coverage; establish the proposed Rack-first decision. Full CI must pass before merge. Real provider tests, production storage, and security review are not replaced by synthetic evidence.

## SCIM One v2 follow-up

The five batches remain unchanged in count. The security requirements are refined in ADRs 0017-0021, the [threat model](../security/threat-model.md), [threat catalog](../security/threats.yml), [standards registry](../standards/registry.yml) and [release gates](release-gates.yml).

- Batch 1: design and verify trusted context, route binding, scope, transaction and retry contracts.
- Batch 2: native schema registry, bounded filter AST, generic atomic PATCH and standards coverage.
- Batch 3: Rails integration, CRMable, SQL query-count helpers, batch loading and live provider acceptance.
- Batch 4: pinned provider profiles (design and test before live acceptance), ETags, collision policy, metadata-only audit, durable outbox contract and security verification.
- Batch 5: post-GA RFC 9865 cursor pagination, Bulk, optional idempotency-key replay, additional profiles, RFC 9967, RFC 9944 research and ecosystem tooling.

The first Rack increment passed CI, PostgreSQL reference acceptance and Quint experiment at `b809e77707a257901f39b7de3a5647cd4da4220f`. Those results do not close the new gates. The follow-up commit is specification-only; implementation and verification remain open.

## v3 GA cutline

GA focuses on Users/Groups, native schema resources, declared filter/PATCH capabilities, index pagination, conditional writes, production-like Rails integration, explicit directory-bound provider profiles, no automatic account linking, scoped duplicate prevention, metadata-only audit and an optional durable handoff contract. Require threat-model sign-off, negative tenant/directory tests, rollback/retry evidence and live Okta/Entra acceptance; unavailable external access remains an open gate, not certification. Cursor pagination, Bulk and exact idempotency-key replay are not GA prerequisites. The current alpha does not implement these future capabilities.

## Runtime increment: credential-bound static mounts

Added optional `Authentication#bound_to` and `Rack::Application route_scope:` without changing existing adapter/policy signatures. Five new focused authentication tests and three Rack integration tests cover equality by both scope keys, denied cross-tenant/directory access, invalid/revoked credentials, header spoofing and no dispatch on mismatch. Local Ruby 4.0.10: existing authentication tests plus new scope binding tests, 15 runs / 115 assertions / 0 failures, errors or skips. Base authentication, scope, errors and authentication tests matched HEAD blob hashes; the older source archive is not a complete current checkout. All four modified/new Ruby files passed syntax checks and uploaded blobs match the locally tested files. Full Rack integration and external acceptance require current-head CI. T03 remains partial; dynamic route binding, JWT, profile selection and actual host credential lifecycle remain open.

## Runtime increment: compatibility profile boundary

Previous static mount binding commit 844d8d097e52b7288472115e5899e895bddd49ab passed CI, PostgreSQL reference acceptance and Quint experiment. Added credential-attested immutable profile and gated the existing narrow active PATCH string-boolean coercion; preserved legacy default and all adapter signatures. Added root search profile consistency and spoofed header regression tests. Local Ruby 4.0.10 from previously verified MCP artifacts: 27 focused authentication/scope/UserWire/profile tests, 233 assertions, zero failures/errors/skips. Authentication and wire baselines plus existing focused test blobs were reconciled with HEAD; five edited/new local file blobs match the GitHub upload. Three HTTP implementation files were edited against exact GitHub source via MCP; full Rack integration CI is required. T04 remains partial; no actual IdP compatibility certification, durable directory configuration or strict-by-default migration is claimed.

## Runtime increment: optional mutation unit of work

Previous profile commit 511b466e6693f290ea170336e737924087ffef67 passed CI, PostgreSQL reference acceptance and Quint experiment. Added MutationTransaction and per-resource unit_of_work configuration for create, replace, patch and remove. The mutation block includes authorization, persistence, snapshot validation, projection and eager response serialization. Existing adapter signatures, read paths and dependency footprint are preserved. Local Ruby 4.0.10 / JSON 3.2.0 / Minitest 6.1.0 from retained MCP artifacts: 10 focused transaction-contract tests, 28 assertions, no failures/errors/skips; both locally tested files match uploaded Git blobs. Three Rack implementation files and eight HTTP integration tests were prepared against exact current GitHub source via MCP; they require current-head CI. The local source archive is still not a complete current checkout. Reference database and CRMable acceptance for the new boundary remain open. No mandatory outbox, automatic retries, ETags or production transaction guarantee is claimed.

## Runtime increment: PostgreSQL transaction acceptance

Added a reference-only transaction owner that shares a fiber-local connection across scoped adapter calls and the optional mutation response boundary. The owner rejects nested outer units, different tenant/directory reuse and aborted COMMIT results, and clears its context on exit. The previous direct adapter mode remains available. The existing PostgreSQL acceptance suite now uses the outer unit of work and includes database-backed HTTP rollback and duplicate-prevention regressions. Local PostgreSQL 17.12 and pg 1.7.1 were obtained through the existing MCP artifact (five SHA256 checks passed). Ruby 4.0.10 ran seven focused real database transaction tests, 22 assertions, zero failures/errors/skips; local transaction owner and test blobs were reconciled. The complete HTTP acceptance suite on current HEAD requires remote CI. No production pool, actual lost-network simulation, arbitrary host isolation or exact response replay is claimed.

## Hardening and release preparation

Commit 545b1b4a1494a95094c82928ecae6a40ef7cb410 passed CI (186 tests / 26,763 assertions), PostgreSQL acceptance (15 tests / 79 assertions), isolated package smoke (41 files), Rails/external acceptance and Quint. Retrieved artifact 16440922973 from CI run 48620414906 via MCP; manifest SHA256 checks 114/114, core lock blob 233bd0132b99ddc2692e1c7379e70b8b3d6c4301 and Rails lock blob ad28d84213c7e09e72cb3cec4012bc1e2fa97755 match the reviewed HEAD. The artifact manifest names the CI merge commit 6e35e0445482e0c5712f57584d9552a8bf18e9ca. Verified 15 core and 95 Rails checksum entries against the committed lockfiles, counting the shared Bundler archive in both. The new verification script passed the authentic artifact and rejected missing, modified, extra gem files and a modified cached lockfile on Ruby 4.0.10. The export script now invokes this verification before publishing the artifact; isolated package checks explicitly cover the new APIs.

See docs/security/release-preparation.md. Full fresh vulnerability scan, protected release configuration, private disclosure channel, production host and real provider acceptance remain open. No publication or merge authorization inferred. No new runtime dependency.

## Batch 1 reconciliation and advisory audit runner

Head 3c3b0ede142d5d5e12886c316822f25fb183f1e1 passed CI 48626709034, PostgreSQL reference acceptance 48626709045 and Quint experiment 48626709040. Add a separate read-only advisory audit workflow for both locked bundles, with a fresh RubySec database clone, exact revision and lock digest evidence, and no ignore exemptions. Findings, scanner failure and missing reports fail the job. Local YAML and embedded Bash syntax checks passed; this is not evidence of a completed network advisory scan. RubyGems OIDC setup remains a separate explicitly approved operation; see the release runbook. Batch 1 implementation can be reviewed independently of publication, but G01/G02 remain open until outstanding evidence is verified. No publication or merge in this increment.
