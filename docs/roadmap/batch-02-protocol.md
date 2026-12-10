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

## Increment 2A.1: immutable native discovery registry

Extracted the exact current built-in User, Group and optional Enterprise discovery descriptors into BuiltInSchemas and an immutable SchemaRegistry. DiscoveryEndpoint builds the registry once from mounted endpoint flags and serializes mount-dependent locations per response. Schema and resource type descriptors remain native SCIM documents, not JSON Schema. Registered identifiers and nested attribute names reject case-insensitive duplicates; resource schema references must resolve; unsupported attribute types and non-complex subattributes are rejected. The registry detaches mutable caller input, freezes shared metadata, and does not authorize attributes or enable arbitrary routes.

Local Ruby 4.0.10 using retained MCP toolchain: seven focused tests, 34 assertions, zero failures/errors/skips. Discovery metadata parity: 96 valid configuration/root pairs, 192 document comparisons against prior local discovery metadata; the extracted built-in definitions match the exact current GitHub source transformation by blob SHA. All three new locally tested files match the uploaded Git blobs. The older local checkout is not the complete current Rack tree; the DiscoveryEndpoint wiring and complete independent acceptance must pass remote CI. This is only the first 2A increment: full typed attribute semantics, schema DSL, custom extension/path resolution, request validation integration and custom resource execution remain open. Existing discovery capability flags stay conservative; no new protocol capability or provider certification is advertised.

## Increment 2A.2: declarative schema descriptors and namespace-aware resolution

Previous registry head 208f18b2c6a2860e873f54f5f5348cd01fb1a628 passed CI, dependency audit, PostgreSQL reference acceptance and Quint. Add SchemaDefinition.define for bounded URN-based schema metadata, with typed attributes, cardinality, required, mutability, returned, uniqueness, caseExact and one level of complex subattributes. The DSL returns immutable native discovery descriptors. SchemaRegistry#resolve_attribute returns a canonical schema ID, path segments and both parent/leaf descriptors. Match qualified namespaces and attribute names case-insensitively per RFC 7644 section 3.10; unqualified paths intentionally resolve only the core schema to avoid extension ambiguity. Resolve only schemas attached to the requested resource type, not the global registry. Preserve the $ref subattribute used in SCIM reference metadata. Limit descriptor paths to 2048 ASCII bytes and one subattribute. Reject unknown/disabled schemas, malformed paths and collisions. This helper does not yet handle implicit common attributes (id, externalId, schemas, meta), filter value paths, whole-extension PATCH paths, referenceTypes/canonicalValues DSL options or payload validation. No runtime discovery capability, authorization, host adapter contract or route is changed. Local Ruby 4.0.10 from retained MCP artifacts: 13 registry/DSL tests, 77 assertions, zero failures/errors/skips; the six new tests also pass independently. Four edited/new Ruby files matched local Git blob SHA. Full CI for the new commit remains required.

Example:

```ruby
extension = Scimable::Protocol::SchemaDefinition.define(id: "urn:example:extension:2.0:User", name: "Custom") do |schema|
  schema.attribute("costCenter", type: "integer")
  schema.attribute("manager", type: "complex") do |manager|
    manager.attribute("value", required: true, case_exact: true)
  end
end
# Attach the descriptor explicitly to a registry and resource type before resolution.
```

RFC reference: https://www.rfc-editor.org/rfc/rfc7644.html#section-3.10
