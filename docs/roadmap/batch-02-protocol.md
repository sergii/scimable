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

## Increment 2A.3: implicit common attributes and bounded value validation

Prior head b69feca416c738b52638f78f8f02860b24beb4dd passed CI 48636552175, PostgreSQL reference acceptance 48636552011, dependency audit 48636551999 and Quint 48636551944. CommonAttributes defines implicit id, schemas, meta (resourceType, created, lastModified, location, version), and externalId only for explicitly enabled resource types. The resolver includes these in the base resource namespace without duplicating them in discovery documents or exposing them through unrelated extension namespaces. Newly registered core schemas cannot redefine implicit common attributes; older schema import compatibility is not implemented. Metadata resolution is not a claim that timestamps, ETags, global ID uniqueness or all filter operators are implemented by existing endpoints.

ValueValidator checks decoded JSON values against trusted descriptors: bounded Unicode strings, literal booleans, integers, finite Float decimals, a bounded xsd:dateTime subset, URI syntax only, standard Base64 (optional omitted padding), and complex objects. It checks cardinality, required assignment, unknown/duplicate subattributes and at most one primary value. Null and empty multi-valued arrays are unassigned; scalar false is assigned. Decimal lexical precision/exponent semantics, alternate base64url encoding, full xsd:dateTime lexical coverage, canonicalValues/referenceTypes enforcement and whole-resource schema membership are not implemented here. It performs no reference fetching, persistence, coercion, uniqueness or host authorization. Bounds are per string/collection, not an aggregate request limit; the existing transport limits remain unchanged.

The separate leaf assignment guard accepts a resolved single-valued primitive and actual current value supplied by trusted code under the mutation transaction. It rejects readOnly ancestors, immutable changes after assignment and unsupported whole-complex/multi-valued operations. Full operation semantics (ignored read-only input on replace, inherited immutable state, required siblings, filtered changesets and rollback) must be handled by the future operation-aware engine; the guard is not connected to Rack endpoints. Existing wire validators and capability flags remain authoritative. No new runtime gem dependencies; Date and URI are Ruby 4.0.10 default gems, standard Base64 uses core pack/unpack.

Local Ruby 4.0.10 with retained MCP runtime and Minitest 6.1.0: 20 focused registry/DSL/value tests, 173 assertions, zero failures/errors/skips. Seven edited/new files matched local Git blob SHA before upload. Full current-tree CI remains pending; the local fixture is a focused protocol subset, not the full current checkout.

References: RFC 7643 sections 2.2-2.5, 3, 3.1 and 3.3 (https://www.rfc-editor.org/rfc/rfc7643.html). Next: bounded Filter Lexer and Parser, with explicit schema and operator semantics before any integration or discovery capability changes.

## Increment 2B.1: bounded filter syntax and immutable parsed AST

Prior head f2003a15f48f68647ee93b55eef24602d80a7fe3 passed CI 48642496134, PostgreSQL reference acceptance 48642495758, Quint 48642495791 and dependency audit 48642495864. Add Protocol::Filter::Lexer and Parser, with comparison (eq/ne/co/sw/ew/gt/lt/ge/le), presence, and/or/not, grouped expressions, single-level value-path predicates and qualified URN attribute paths. Preserve the original namespace spelling and exact JSON number lexemes for later semantic conversion, decode and validate Unicode JSON strings, and freeze parser-produced nodes, strings and operand arrays. The lexer retains byte offsets; all malformed filters return a sanitized invalidFilter WireError. Input limits: 2048 bytes, 256 non-EOF tokens, 128 expression nodes, 16 recursive group/value-path levels. These are syntax limits, not evaluator or database cost guarantees. The bounded syntax supports registered URN-shaped namespace syntax, rather than every URI form; $ref, ASCII tab, surrounding/grouping whitespace and optional whitespace after not are explicit compatibility extensions. JSON true/false/null remain lowercase; nested value paths and post-value-path suffixes are rejected for filter syntax. Numeric lexemes require bounded semantic conversion before evaluation. Manually constructed Data nodes are not a trusted AST boundary. No filter execution, operator/type semantics, schema validation, query compilation, Rack integration or new advertised capability is included. Existing equality filters stay authoritative. Reference: RFC 7644 section 3.4.2.2 (https://www.rfc-editor.org/rfc/rfc7644.html#section-3.4.2.2).

Local focused protocol checkout on Ruby 4.0.10 using retained MCP toolchain: nine new parser tests, 167 assertions; cumulative schema and parser suite 29 tests, 340 assertions, no failures/errors/skips. An additional local deterministic random-input smoke check with seed 7644, 10,000 generated strings, found no unexpected exceptions (not comprehensive fuzz or proof). All three edited/new Ruby files match uploaded Git blob SHA. Current-head full CI remains pending. No new gemspec dependencies (StringScanner is available in the verified Ruby toolchain).

Next: schema-bound semantic compilation and reference evaluator, including operator/type matrix, caseExact, null/unassigned behavior, correlated value-path predicates and runtime work limits before any transport integration.
