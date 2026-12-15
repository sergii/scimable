# R6 Patch C - shared evidence, performance and DX

Scope: R6.12, R6.18, R6.19. Single cumulative candidate; no new runtime capabilities. R6.13 remains a separate evaluation. The baseline is Patch B merged into main. Do not interpret acceptance as independent security certification or release authorization.

## Gate matrix

- Shared baseline: same 14 HTTP scenarios, dedicated and embedded must pass on SQLite and PostgreSQL; two native Scimitar configurations provide comparative results, including failures, not a forced-green competitor.
- Shared security: authentication, authorization, cross-tenant and cross-directory denial, directory-bound mounts, duplicate races, membership races and rollback. Both modes use actual scoped reference tables; embedded additionally exercises non-SCIM business tables from Patch B.
- Reload: actual fresh Rails installed package, enable reloading, rebuild two mounted configurations in to_prepare, assert replacement of model classes and adapters, stable IDs and mount scope binding across two reloads. Host owns rebuild wiring; no global reloadable model cache.
- Benchmark: four profiles (Scimable dedicated/embedded, Scimitar native/batch lookup), same five HTTP workloads, 50 and 200 users in directory A, ten groups with 20 memberships each, one foreign user. Twenty sequential samples after three warmups per cell, p50/p95 wall latency, uncached non-schema/non-transaction SQL counts, allocated Ruby objects and process RSS snapshots. Concurrent user-list contention: two/four workers, five attempts each, report successes, failures, throughput and p95. No latency threshold or unsupported performance ranking. Same runner type and versions, not the same process or controlled production infrastructure. Do not compare allocation counts with memory bytes or infer leaks from RSS.
- DX: fixture source segments and explicit setup steps, no measured human completion time. Fresh generated dedicated install, embedded mapping/policy guide and generator tests, both DSL styles, doctor, and native Scimitar model/controller mapping. Segment LOC are descriptive only (different optional feature coverage).

## Limitations

Bounded synthetic fixture sizes, not production-scale or statistically rigorous cross-run performance claims. No load-balancer/network or multi-process database contention, no independent security review, no live Entra. Embedded custom resources and enterprise extensions remain unsupported. Reload fixture reuses generated physical tables under disjoint route scopes for controlled testing; actual host table behavior is separately covered. Existing application migration/backfill and identity ownership remain host responsibilities. CRMable production performance and DX user study not evaluated.

## Evidence

Pending exact candidate CI. Retain per-provider JSON, matrix, benchmark report, shared acceptance logs and resolved dependency lock. No PR until both databases and the fresh Rails reload witness pass.
