# R7.4a - Internal architecture seams

Status: first behavior-preserving candidate, not a public API change.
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
