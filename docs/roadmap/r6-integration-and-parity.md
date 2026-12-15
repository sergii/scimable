# R6 - Architecture, DX, enterprise integration and feature parity

Status: bounded implementation A-D merged; closeout E1-E5 candidate, remaining release and host gates tracked in [R6 closeout](r6-closeout.md). Original planning baseline: Scimable 7163625ea79e38921f6b3a7dabe9c876c9ce80ef, CRMable 86d9dd737d5c7bce06f031074d2d0d5620d87c9b. No implementation or publication approval implied. See ADR 0022 and RFC 0040. This consolidates the preceding R6 proposals; IDs below supersede earlier informal numbering.

## Work sequence

| ID | Priority | Owner | Scope / exit evidence |
|---|---|---|---|
| R6.1 | P0 | Scimable | Capability discovery: explicit implemented/enabled/verified/advertised distinctions; adapter-specific HTTP acceptance; retain false for incomplete general features |
| R6.2 | P0 | Scimable | [Namespaced dedicated generator](r6-02-namespaced-models.md), unchanged schema, old-model conflict detection, safe idempotent fresh installation and docs |
| R6.3 | P0 | CRMable | Organization, membership, teams, explicit directory binding, IdentityLink/GroupMapping with tenant invariants |
| R6.4 | P0 | CRMable | Transactional application outbox + pseudonymous audit, source-aware grants, desired-state reconciliation and access/session lifecycle |
| R6.5 | P0 | Scimable | Symmetric comparison baseline before adding parity features: independent native Scimitar fixtures and shared contracts |
| R6.6 | P1 | Scimable | Enterprise/core profile persistence and roundtrip, read/write mapping; scoped manager references |
| R6.7 | P1 | Scimable | Custom schema extensions: descriptors to validation, discovery and persisted CRUD |
| R6.8 | P1 | Scimable | Queryable attributes: mapped scalar/nested/multivalued filters and batch scoped lookup; independent HTTP filter coverage |
| R6.9 | P1 | Scimable | Advanced PATCH: extension URNs, complex/multivalued paths, atomic ordered operations, mutability and validation; track active-removal deviation |
| R6.10 | P1 | Scimable | Custom resource types: registration, routes, policy and storage; schema metadata alone does not enable execution |
| R6.11 | P1 | Scimable | Explicit lifecycle/mapping hooks, timestamps, configurable mutability within protocol rules; no hidden callbacks |
| R6.12 | P1 | Scimable/CRMable | Comparable performance: latency, SQL count, allocations/memory, contention, directory size and concurrency |
| R6.13 | P2 | Scimable | Remaining parity evaluation: sanitizer, Basic auth, alternative DB adapters; decide based on use case/security, not automatic scope |
| R6.14 | P1 | Scimable | Integration mode configuration, explicit build-time selection, unchanged existing APIs |
| R6.15 | P1 | Scimable | Embedded resource mapping DSL (mixin and independent PORO equivalent) |
| R6.16 | P1 | Scimable | Embedded ActiveRecord adapter, scoped identity binding and atomic lifecycle contract |
| R6.17 | P1 | Scimable | Mode-specific generators, migration and doctor; no silent model modification |
| R6.18 | P1 | Scimable | Shared embedded/dedicated acceptance plus security and reload tests |
| R6.19 | P1 | Scimable/CRMable | Comparative DX and native Scimitar parity evidence, integration code and setup effort |

Start with [R6.1](r6-01-capability-discovery.md) as a bounded discovery contract review/test increment, not blindly enabling general flags. Establish the symmetric evidence baseline R6.5 before parity implementation. R6.14 design/config contract precedes R6.15/16; coordinate R6.7-11 with the shared mapping contract rather than separate engines. R6.17 follows adapter readiness; R6.18/19 require both working modes. Do not treat every row as a mandatory feature for alpha. Reassess sequencing at each gate; no scope expansion within a batch.

## CRMable integration invariants

- Four dedicated models are plain namespaced app-owned ActiveRecord models. Directory has explicit organization relation and enforced tenant-key consistency; business classes referenced with ::User, ::Membership etc. No model callbacks/dependent: behavior for provisioning; storage deletes memberships with delete_all.
- IdentityLink records authenticated directory + SCIM ID and scoped business membership; survives SCIM DELETE (no FK to deleted SCIM User). No email/externalId auto-link. Nullable external_id and profile JSON are current optional User mappings via explicit configure; externalId is client data, not proof of account ownership.
- GroupMapping targets business teams/approved roles. AccessGrant tracks independent source ownership, including directory/group ID. Keep manual/other grants when authorized; remove source-specific grants on group/member/user delete or policy change. Define effective access, precedence and session policy explicitly.
- Keep pseudonymous security audit separate from internal application outbox. Compose current mutation_journal callback with host writer; same actual database connection and transaction, return exactly true, no raw body persistence or external delivery. CREATE ID via validated response body (id retained in projection); other operations use supplied id. User/group resource types are singular in journal, Rails authorization resource kinds plural. Internal IDs are sensitive and access/retention controlled.
- Outbox event is a durable signal; reconcile current desired state including deleted resources and previously granted membership sources. At-least-once, idempotent processing, claim/retry/recovery, serialization per scope or equivalent stale-write protection; do not treat order of event delivery as authoritative. Set explicit maximum deprovision latency/fail-closed session policy before live use.
- Acceptance: create/link, deactivate/reactivate, group membership add/remove, user/group delete cleanup, independent grants, outbox failure rollback, repeat/out-of-order/concurrent processing, cross-tenant denial, session revocation/latency. Reference and synthetic first; live Okta only with approved isolated lab credentials. Entra remains unavailable. No live account linking changes until approved.

## Symmetric comparison and parity limits

Baseline Scimitar 2.15.0 native and batch member resolver on both DBs; retain existing 28 shared contracts and optional features as separate profiles. Add existing models, nested/multivalued attribute mappings, custom extensions and resource types, mapped filtering, lifecycle hooks, timestamp mapping, mutable attributes and scoped lookups. Do not count unimplemented optional behavior as an RFC violation. Record fixture setup effort, source versions, failures, skips, limitations and actual logs. Repeated add is resolved by documented batch resolver; PG compound filter failure observed in configured comparison, not universal finding. No performance or overall conformance claims from pass counts.

Dedicated remains the default; embedded opt-in uses same schema and protocol engine. Custom Rack API stays supported. Do not widen protocol capabilities before adapter evidence. No mandatory business-domain coupling, Rails core dependency, backward runtime matrix, automatic identity mapping or automatic publishing.

## Release and security

R5.5 remains partial. Independent review, live cross-directory and revocation, real Entra, toolchain/experimental lock triage, owner support policy, verified private disclosure, protected refs/environment, publisher ownership and explicit publication approval remain open. R6 does not close any of these. R5.6 rehearsal passed on main; no released gem.

## Cumulative delivery plan

Patch A combines R6.5-R6.11 in one candidate branch and one eventual PR. First establish the native parity witness; then implement shared mapping/schema execution, enterprise persistence, custom extensions and resources, query/PATCH and hooks. Separate logical commits and preflight evidence, no PR until all agreed gates pass. Patch B covers R6.14-R6.17, Patch C covers R6.12/R6.18-R6.19, Patch D evaluates R6.13. This grouping does not mark any unimplemented functionality complete.

### Patch A preflight checkpoint (2026-12-15)

Candidate `688d31947fc22b96cc92b11995481302758a3b01`, independently checked out by [preflight 49430960695](https://github.com/sergii/scimable/actions/runs/49430960695): SQLite and PostgreSQL passed. Across both jobs, 142 test executions, 2,054 assertions, zero failures/errors/skips; includes repeated Batch 3 fixtures and protocol tests, not 142 distinct contracts. Comparative matrix: Scimable 54/54, Scimitar 2.15.0 native 48/54, batch resolver 50/54 (27 scenarios per database, three profiles). Baseline Scimable 34/54. Both custom resource cases and lifecycle/timestamp cases now pass on Scimable. These are configured fixture results, not general RFC compliance, performance measurements, or independent security certification.

R6.5-11 bounded checkpoint passed; permanent source/installed-gem acceptance and complete PR CI remain required before merge. Limitations: custom executable schemas read-write only; no custom reference/uniqueness policy; explicit document filters are bounded to 500 scoped rows; custom resource extensions, Bulk, ETags and sorting disabled; lifecycle mapping limited to User profile; direct timestamp changes only, no indirect projection propagation. General discovery flags remain conservative. R5 release and security blockers are unchanged. No gem publication.

### Patches B/C merged, Patch D evaluation

- [Patch A PR 32](https://github.com/sergii/scimable/pull/32), [Patch B PR 33](https://github.com/sergii/scimable/pull/33), [Patch C PR 34](https://github.com/sergii/scimable/pull/34) merged. These are bounded implementation/evidence increments, not proof that every original roadmap criterion is complete.
- Patch C [preflight](https://github.com/sergii/scimable/actions/runs/49433816106): 34 test executions, 632 assertions; 28/28 shared contracts per Scimable mode across two databases; 1,600 sequential measurements, 480/480 concurrent requests across all four profiles; real fresh Rails reload. See [Patch C](r6-patch-c.md) for methodology and limits.
- [Patch D (R6.13)](r6-patch-d.md) records remaining parity decisions and verification gates. No automatic scope expansion. Configurable mutability and embedded extension parity are explicitly deferred, not implemented. CRMable-specific and release/security criteria remain separate.
