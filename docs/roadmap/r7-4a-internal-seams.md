# R7.4a - Internal architecture seams

Status: Slices 1-2 merged; Slice 3 candidate. No public API change.
Baseline: `31811c9ec8516d416a7dd696455b3f601aa9722a` (R7 A-C engineering closeout merged).

## Inventory and order

| Existing component | Responsibility | Extraction decision |
|---|---|---|
| RailsIntegration::Storage (747 lines) | Mapping descriptors, schema checks, scope/transaction orchestration, dispatch, read projection, filter compiler, mutation and references | Extract private query helpers first; retain the current Storage class, scope and transaction entry points |
| EmbeddedStorage | Explicit host mappings, same Storage paths and extra group deprovision guard | Preserve inherited behavior and guard |
| Patch::Application (424 lines) | Registry-bound parse/preparation and pure snapshot mutation | Separate pure post-parse normalization first; keep Prepared and Run contracts |
| Storage#write, #user_change, #group_change, #sync_members, #enterprise_columns | Mutation, guards, scoped references and write ordering | Later small extraction after query/preparation acceptance; no new mapping DSL yet |

## Slice 1

- Move list, bounded document filtering, SQL compilation and page membership aggregation to a private StorageQueries module. Existing method bodies are retained except explicit Storage constant qualification. Storage retains ownership of the pool, scope checks, unit of work, snapshot and relation helpers. This is an internal extraction, not a reusable standalone repository or a new public capability.
- Extract the existing post-parser Okta normalization into private Patch::Preparation.normalize. Pass parsed changeset and trusted mount resource type/core/route ID explicitly. Prepared still binds the same engine and Run still performs mutation and validation.
- No change to schema, public endpoint API, discovery flags, lifecycle, auth, locks, transactional order, exception mapping, persistence or Ruby policy. No new runtime dependencies.

## Acceptance before merging

Run exact candidate core (including PATCH profiles, strict parser, rollback and scope tests), package verification, fresh installed Rails, full source/installed Batch 5 SQLite and PostgreSQL, credential lab, generic and pinned Go raw/adapted diagnostics, plus dedicated/embedded comparative acceptance in PR CI. Preserve existing negative witnesses. Confirm moved methods remain private and package includes both files. No gate closure or performance claim based on file movement.

## Subsequent slices

Separate explicit scoped reference resolution and mutation planning from write orchestration, with tests for foreign-scope manager and member IDs, immutable fields, guard denial, failed serialization and rollback. Then inventory schema/mapping plans for RFC 0042. Do not introduce universal mapping or migrate model ownership until these seams are verified.

## Slice 2 - scoped reference resolution

Slice 1 [PR #41](https://github.com/sergii/scimable/pull/41) merged as `e0f757d724c2067d73f517d8552555c74d18a0ea`, after 7/7 preflight and 21/21 PR checks; all eight post-merge workflows subsequently passed.

Extract private StorageReferences. Manager and group member checks share one explicitly scoped existence lookup using the existing Storage relation builder. Manager self-reference and missing/foreign reference rejection remain unchanged; member resolver still compares the supplied Scope to authenticated keys before lookup. Keep all checks at their original positions inside write planning or enterprise column projection, with the original transaction, pool, directory lock, foreign keys, authorization and error mapping. This does not add a general resource resolver or custom reference support.

Extend enterprise acceptance for sibling directory, foreign tenant and missing manager IDs, failed create and multi-op rollback. Extend shared-mode membership acceptance for sibling directory, foreign tenant and missing IDs, rejection on create and PATCH rollback, and private seam visibility. Run on SQLite/PostgreSQL from source and installed package. Preserve positive, self-reference, delete restriction and concurrency witnesses. Full exact-candidate preflight and PR CI required. No release gate changes.

## Slice 3 - mutation planning

Slice 2 [PR #42](https://github.com/sergii/scimable/pull/42) merged as `705092da219f936d0957e0c698b4c92308f19763` after 7/7 isolated preflight jobs and 21/21 PR checks. Post-merge CI pending at Slice 3 preparation.

Extract private StorageMutationPlanning: user/group mutation preparation, existing trusted profile mapping and immutable checks. Storage calls plan_mutation after obtaining the same scoped record snapshot and resource ID. Keep the original order: User/Group proposal, PUT immutable omission preservation, mapping hook, immutable reassignment rejection, label validation, active/deprovision guard, mapped attributes and scoped manager validation, timestamps, record write, membership synchronization, final scoped readback. Group reference reads and the host mapping hook remain inside the active transaction. This seam is not a pure or independently callable public planner; no new mapping DSL, normalization contract or mutable command format. Custom-resource execution is untouched.

Add dual-mode tests for hook input and transaction context, preservation of immutable PUT omissions before mapping, rejection of invalid PATCH before mapping and failed post-mapping immutability rollback. Assert extracted methods and module are private. Repeat full source/installed Batch 5 SQLite/PostgreSQL and candidate preflight; run full applicable PR CI before merge. Release gates unchanged.
