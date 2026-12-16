# RFC 0042: Universal Resource Mapping

Status: proposed design for review; no runtime behavior, public API or release-gate change.
Baseline: `91caafb5583984ffb1fdc5520d63d3837e9b36da` (R7.4a slices 1-4 merged; last main CI not yet attested).
Related: [RFC 0040](0040-integration-modes.md), [R7.4a](../roadmap/r7-4a-internal-seams.md), [R7 roadmap](../roadmap/r7-review-driven-improvements.md).

## 1. Problem and existing contract

Dedicated and embedded User/Group already share the Rails storage descriptor and execution path. They do not yet share a schema-driven mapping compiler with custom resources. The R7.4a private modules are seams, not independent objects. Introducing another DSL on top of those branches without converging their contracts would increase coupling.

| Current source | Actual responsibility | Proposed direction |
|---|---|---|
| Protocol::SchemaRegistry / AttributeResolver | Immutable schema and resource descriptors, attribute lookup; no route authorization | Keep protocol authority, mount-local registry |
| RailsIntegration::Resource | Built-in model/column mappings and enabled optional storage | Compile into a common internal plan |
| EmbeddedMapping / Model | Explicit scalar/name/collection mappings; PORO or mixin | Preserve declaration syntax; lower to same plan |
| CustomResource / CustomResourceMapping | Own core schema registry, bounded JSON document mapping, dedicated-only | Later lower document-backed mappings without expanding support |
| Configuration#build | Mode checks, storage verification and mount construction | Compile and validate before exposing routes |
| StorageQueries / StorageReferences / StorageMutationPlanning / StorageWrites | Private helpers sharing Storage state | Gradually consume explicit plan and scoped collaborators |
| EmbeddedStorage | Same built-in storage plus explicit group delete guard, custom resources rejected | Preserve ownership and deletion policy |
| Rack::Capabilities | Mount-specific options, conservative advertised flags | Keep independent from schema declaration and compilation |

The current Rails configuration requires User and Group together, one pool, distinct mapped models/tables and composite tenant/directory keys. Dedicated profile JSON and embedded columns are not identical capabilities. Manager and extensions are supported only by existing supported mappings. Custom resource documents are bounded and not a generic relational schema. Keep these constraints until individually reviewed and tested.

## 2. Proposed architecture

Declaration -> schema resolution -> internal MappingPlan -> verified mount -> scoped runtime.

- Schema describes the wire contract: URN, path, type, cardinality, requiredness, mutability, caseExact, returned behavior. No database or authentication policy in the schema.
- Resource definition binds core/extension schemas and endpoint identity. No route just because a schema exists.
- Mapping declaration describes explicit host storage bindings. Existing dedicated helper, explicit resource options, embedded PORO/mixin and custom document declaration remain supported entry points.
- Compiler checks the declarations against the same resolved mount schema and supported storage capabilities. It produces a deeply immutable mount-local plan; no dynamic lookup from a request value.
- Storage verification checks database constraints and pool, not only descriptors. Failure prevents mounting.
- Runtime consumes explicit bindings and scoped collaborators inside the existing unit of work. HTTP authorization, provider profile, protocol normalization, projection, journal and serialization remain separate responsibilities.

Working names MappingCompiler, MappingPlan and AttributeBinding are internal proposals, not new public constants. Do not introduce a second schema registry or a generic repository interface before identifying the actual data/operation contracts.

## 3. Proposed plan contract

A plan records resource identity, schema references, explicit model and stable ID binding, tenant/directory scope binding, ownership/delete policy, and attribute bindings. Each binding records a resolved canonical schema path, storage kind and read/write/query strategies allowed for that path. Keep trusted hook and policy collaborators separate from immutable value metadata. Use an explicit finite set of strategies, not arbitrary SQL or callbacks supplied by payloads.

Initial storage strategies: scalar column, folded label companion, named complex subattribute, bounded JSON profile/extension/document, scoped manager reference, scoped group membership relation, server-generated/read-only identity and metadata. Do not allow overlapping columns, writes to identity/scope, unknown or duplicate canonical paths, incompatible types/cardinality, unsupported filters or hidden reference inference. JSON subpaths sharing a declared container are intentional; they cannot implicitly claim query support.

Track write applicability separately from protocol mutability; immutable initial assignment is not ordinary read-only. Respect PUT omission, PATCH semantics, active true/false/optional nil, return projection, normalization and case sensitivity. Query plans must select existing SQL compiler or bounded document path and preserve current limits and ordering. No fallback to unbounded Ruby scans.

Plan shape example (illustrative internal data, not executable API):

```ruby
# Conceptual compiler output; existing public declarations remain unchanged.
{
  resource_type: "User",
  scope_columns: [:tenant_key, :directory_key],
  id_column: :provisioning_id,
  attributes: {
    "userName" => { storage: :scalar, column: :email, folded_column: :name_key },
    "active" => { storage: :scalar, column: :enabled },
    "name.givenName" => { storage: :scalar, column: :first_name }
  }
}
```

The example is deliberately incomplete; it cannot enable a route or stand in for schema, query semantics, host policy, ownership or database verification.

## 4. Public integration syntax and compatibility

Do not replace RailsIntegration.dedicated, configure/resource, embedded_resource, custom_resource, lifecycle or Scimable::Model during the first implementation. Preserve Scimable::Rails alias, explicit model selection and per-mount mode. Existing embedded mappings are already explicit declarations; no new DSL required to demonstrate convergence. The mode controls ownership/lifecycle and supported mapping combinations, not protocol profile or scope. Adding a new global initializer style, changing model names, or opening new attribute combinations requires a separate API review. Changing mode must never silently migrate rows or link accounts.

## 5. Security and execution invariants

Every query and reference remains authenticated tenant AND directory scoped; preserve composite uniqueness/foreign keys, one primary pool, directory lock, no nested or external transaction, strict identifier and wire validation, bounded membership and document filters. No account linking by email/externalId, automatic model discovery, arbitrary setters or raw SQL. Embedded remove must destroy only directory-owned assignments with its existing explicit guard. Preserve user deactivation/unassignment guard and exact true decisions; retain guard/mapping/validation ordering and restrictive manager FK.

Existing write order remains: snapshot/ID -> mutation preparation -> immutable checks and trusted profile mapping in current order -> name/active validation and guard -> mapped columns and manager check -> timestamp comparison -> scoped write -> membership synchronization -> scoped readback -> lifecycle/journal and serialization before commit. Do not claim that arbitrary host side effects are rolled back. No network side effects added.

Schema or compiled binding alone cannot enable discovery feature flags. Retain per-resource capability evidence, conservative ServiceProviderConfig, and independent full-conformance limitations.

## 6. Incremental implementation gates

| Batch | Scope | Exit witness |
|---|---|---|
| M1 | Internal compiler inventory and shadow plan for built-in current mappings; no runtime consumers | Exact legacy mapping/capability equivalence, invalid plans rejected, immutable plan and mount isolation; no new accepted declarations |
| M2 | Read/projection/query binding consumers in built-in modes | Differential legacy/new rows, filter/sort/page/projection, bounds and scoped SQL witnesses; unchanged flags |
| M3 | Write and reference consumers | Preserve errors, guard and hook order, rollback, timestamps, concurrency, manager/membership isolation; no new persistence API |
| M4 | Existing custom document mapping on the same internal contract | Legacy custom schema and endpoint parity; no embedded custom support or new reference strategy |
| M5 | Remove redundant paths only after equivalence; evaluate optional new declaration API separately | Fresh install, generators/doctor, documented migration and no forced public API change |

For each batch use exact candidate source/installed package SQLite/PostgreSQL acceptance, core, credential lab, fresh Rails, both integration modes, pinned independent diagnostics and applicable PR/main CI. Compare positive AND negative results; independent raw/adapted filter results are diagnostic, not full SCIM certification. Add targeted differential and mutation tests, including duplicate aliases, malformed scope, missing constraints, cross-tenant/directory references, null/immutable fields, policy denial, journal/serialization failure, unsupported queries, repeated builds and Rails reload. Never promote an expected failure or change release gates as a side effect.

## 7. Open design decisions

- Where to construct the exact effective mount registry so the compiler and runtime use identical schema instances or semantically identical descriptors without a second source of truth.
- Which metadata belongs to the common plan versus a resource-specific binding strategy, especially custom JSON documents and membership relations.
- How to demonstrate shadow equivalence without double-executing host callbacks or writes; compare descriptors and test in isolated fixtures.
- Whether a later unified declaration API improves real host integrations enough to justify migration. No new public syntax approved by this RFC.

Non-goals: generic ORM abstraction, arbitrary relations, universal filter support, identity ownership migration, new provider compatibility claims, OAuth/WIF, public gem publication or database support expansion. These require separate work.

## 8. Recommendation

Approve M1 as the next engineering experiment only after reviewing this proposal and the Slice 4 main result. Keep the existing API as the compatibility boundary. Do not start M2 until the compiler's effective-schema source and equivalence tests are resolved.
