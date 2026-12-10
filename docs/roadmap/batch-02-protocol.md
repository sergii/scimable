# Batch 2: Complete Protocol Engine

Base: merged Batch 1 foundation 35c27ac5976d915425f65238d247f3810ea94824. This is an incremental protocol implementation plan, not a full compliance claim. G01 and G02 remain open where host, release and independent review evidence is missing; no publication. G03 is the main engineering gate.

## Reconciliation

Current DiscoveryEndpoint constructs native SCIM schema and resource-type documents inline from Users/Groups endpoint flags. UserWire, GroupWire, UserProfileAttributes and EnterpriseUserAttributes independently define accepted attributes, normalization and operation semantics. Existing equality filters, projection, bounded PATCH and root search are real capabilities, not a universal grammar. Preserve the public endpoint/adaptor APIs and the current acceptance evidence while replacing duplicated metadata incrementally.

## Delivery sequence

| Increment | Scope | Required evidence |
| --- | --- | --- |
| 2A Schema registry | Immutable native RFC 7643 schema and attribute descriptors, resource-type registry, built-in User/Group/Enterprise definitions, existing options, extension namespace collision rules; discovery derived from registry | Descriptor validation, round-trip discovery parity, no mutable shared definitions, disabled capability tests, independent installed-gem acceptance |
| 2B Filter engine | Bounded lexer/parser, AST, RFC operators and value paths, schema-aware semantic validation, complexity limits, reference in-memory evaluator; storage compiler contract, optional Arel compiler after adapter design | Invalid syntax/type/path cases, depth/node/size budgets, property and differential tests, authorization and scope unchanged; no advertised filter capability beyond actual supported semantics |
| 2C PATCH engine | Generic parsed paths, URN preservation, filtered value paths, mutability and type validation, immutable changeset, atomic application and response mapping | Failure preserves original state, persisted rollback via unit of work, bounded complexity, extension collisions, provider-profile regression, independent acceptance |
| 2D Reconcile capabilities | Compute discovery from actual enabled resources/operators/features, coverage matrix and limitations | Exact evidence per capability; failures, skips and unavailable coverage distinguished; full CI before merge |

Do not treat a schema descriptor as authorization or allow arbitrary writable attributes by registering them. Validate against schema and host policy; preserve tenant/directory scope for every query and reference. Keep host-owned persistence/transactions; do not introduce Rails as a mandatory runtime dependency. New resource types and custom extensions require compatible adapter contracts and explicit registration; do not advertise unimplemented routes. Provider-specific behavior remains credential-bound. Cursor, Bulk and exact replay remain post-GA.

Start with 2A: extract reusable schema metadata and preserve existing discovery output, then migrate validators in small testable steps. No runtime implementation is included in this planning commit. Reconcile actual source before edits and run focused local tests with verified MCP binaries, then full remote CI.
