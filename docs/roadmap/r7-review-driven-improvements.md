# R7 - Review-driven improvements and alpha cutline

Status: R7 A-C bounded engineering checkpoint complete (2026-12-16); release decision and remaining engineering track open. See [alpha readiness](r7-alpha-readiness.md). Original proposal 2026-12-15. Baseline: `29353e07718a34ac7ff0ebc68ab1d9a719a5fc88`. R6 engineering complete within stated bounds; no new feature or release approval implied. [Review synthesis](../research/2026-12-15-external-review-synthesis.md). Preserve R5/R6 evidence and existing release gates until an explicit maintainer decision changes them.

## Release track - 0.0.1.alpha1 (proposed non-production evaluation)

| ID | Exit criterion |
|---|---|
| A1 | Resolve active-removal semantics explicitly. No unassigned active may authorize access accidentally; verify strict/adapted provider profiles, POST/PUT/PATCH, host grants, rollback and compatibility. |
| A2 | Independent executable HTTP filter tests with real filter adapter calls, positive and negative scope witnesses. Advertise PATCH/filter per mount only for a verified supported contract; otherwise remain false with explanation. No test-oracle weakening. |
| A3 | Shared credential foundation per RFC 0041: explicit directory-bound bearer enrollment, generated one-time secret, durable current lookup, expires/revoke, safe CLI create/revoke, no automatic credentials; doctor as rake task with existing generator compatibility. Model overlap now, rotation UX later. |
| A4 | Short dedicated-mode quickstart from fresh app to Okta; safe HTTPS test endpoint, explicit scope and policy, no copied real secrets. Verified fresh Rails install, migration, startup, create/revoke and two-directory negative checks. |
| A5 | Exact Ruby 3.3/3.4/4.0 compatibility probes before alpha: locked core, package/install, Rails acceptance, JSON duplicate-key behavior, Prism/minitest constraints. Record pinned patches and outcomes; 4.0 official remains unless maintainer approves expanding support. No weakening dependencies merely to get green. |
| A6 | Automated security regression including mutation checks, scope/credential/revocation/transaction negative tests, current toolchain/advisory triage, artifact digest and isolated rehearsal, confirmed reporting/support limits, protected publisher/environment and explicit release approval. |

Proposed alpha policy: public experimental artifact for sandbox evaluation only, with known limitations prominently documented. Independent audit may become beta/1.0 or production-use prerequisite rather than a public experimental alpha gate, subject to explicit owner approval and no unresolved critical/high findings. Existing release block remains until policy is approved. Real production directories, Gallery eligibility, independent review, live provider coverage and operational acceptance are not established by automated CI. Do not publish or deploy from this roadmap.

## Engineering track

| ID | Priority | Scope / sequencing |
|---|---|---|
| R7.1 | P0 | Protocol completeness A1/A2; Group externalId after bounded protocol gates; expand user attributes without treating roles as permission grants. |
| R7.2 | P0 | DX A3/A4, later list/rotate tasks, block configuration, testing helpers and Scimitar migration; credential implementation depends on R7.3 data contract. |
| R7.3 | P0/P1 | RFC 0041 shared client/secret/access-token model. Alpha minimal static bearer; post-alpha overlap rotation, Basic only for configured compatible directories, client credentials endpoint, WIF assertion verifier and bounded JWKS refresh. ES256 evaluate against required providers, not assumed mandatory. |
| R7.4a | P1 | BEFORE universal mapping: extract internal storage query/write/reference seams and pure PATCH planning/mutation seams, with behavior-preserving cross-mode/source/installed-gem regression. Keep transaction/lock, validation, serialization and rollback ordering. |
| R7.4b | P1 | Universal Resource Mapping: separate immutable schema/resource/mapping plan, directory-owned custom column mappings, embedded support, scoped references, SQL filter compilation, bounded JSON alternative. Expand uniqueness/mutability/returned only with enforced semantics; custom Bulk/ETag/cursor later. |
| R7.5 | P1 | Enterprise Operations: Rails journal/outbox reference, shared budget adapter with atomic counters and TTL, deprovision guard count AND ratio over explicit window, minimum population and last-admin host rule, metadata-only notifications. |
| R7.6 | P1 | Compatibility and API stabilization: audit public/private API, dependency directions, migration support, comparative DX, Ruby matrix; no gem split absent measured need. |
| R7.7 | P1 | Gallery/production and beta gates: independent security review, live Okta second-directory + revocation, live Entra non-gallery, OAuth or WIF provider proof, concurrent sustained per-tenant throughput and operator runbooks. App-specific Microsoft validation and ISV eligibility are separate. |

Dependency order: RFC 0041 -> A3/A4 -> R7.3 issuance/rotation; A1/A2 and A5 can proceed in parallel. R7.4a -> R7.4b -> R7.6. No broad refactor bundled with first alpha protocol/credential work.

## Mapping design guardrails

Independent resource declaration is canonical. An illustrative future API (not executable today):

    class DeviceResource < Scimable::Resource
      # Declare schema, model, attributes and repository references explicitly.
    end

Multiple mount-specific projections may target one domain model. Keep schema metadata, resource definition, mapping and scoped persistence separate. Existing opt-in Scimable::Model delegates to the same contract, never callbacks or implicit global registration; do not require it. Every foreign reference passes through the target repository with the same authenticated tenant/directory and transaction; never traverse unscoped associations or trust wire IDs as host IDs. Reject unmapped writable/queryable attributes and unsafe lifecycle overrides. RFC 0042 is a planned separate proposal after seam inventory, not an implemented API.

## Evidence discipline

Each increment: immutable candidate, isolated preflight, then PR CI and merge only when green. Keep production credentials/deploys, tags and publisher configuration untouched unless explicitly authorized. Expected negative/mutation outcomes must be distinguished from actual failures. No promise of Gallery certification based on synthetic benchmarks. Track owner decisions, actual commits and tests.
