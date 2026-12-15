# R6.13 - Remaining parity decision record

Scope: evaluation, not a mandate to replicate all of Scimitar. Baseline Scimable f5a398a511131f0c448a7310c405375f7be9472b and Scimitar 2.15.0 (locked in experiments/scimitar/Gemfile). No new runtime behavior in this patch. Review decisions when a concrete integration requires a missing capability.

## Evidence and decisions

External references: [Scimitar 2.15.0 README](https://rubydoc.info/gems/scimitar/2.15.0), [upstream changelog](https://github.com/pond/scimitar/blob/main/CHANGELOG.md), [RFC 7644 section 2](https://www.rfc-editor.org/rfc/rfc7644.html#section-2). Upstream documentation is feature evidence, not proof of every implementation path.

| Area | Current Scimable boundary | Decision |
|---|---|---|
| Request sanitizer | Strict MIME allowlist, 128 KiB bounded read, valid UTF-8, duplicate JSON key rejection, field allowlists and schema validation. Scimitar exposes a custom sanitizer for clients with nonstandard content types. | REJECT unrestricted pre-validation sanitizer. Defer named, narrowly scoped compatibility profile if a real client requires it; preserve canonical validation and limits. |
| HTTP Basic | Host-verified Bearer principal, scope-bound mount, separate authorization, per-request verification and host-owned revocation. Scimitar supports Basic, token and custom authentication. | DEFER Basic and other schemes until required by a named provider. No password store, silent downgrade or generic credential bypass. RFC 7644 encourages stronger methods over Basic. |
| Alternative persistence | Core Rack endpoints consume host adapter and unit-of-work callbacks; Rails and ActiveRecord are not core dependencies. Reference Rails adapter requires SQLite/PostgreSQL, scoped constraints and same pool. Scimitar supports other stores via lower-level controllers, with additional host work. | ALREADY COVERED at storage-neutral contract level. DEFER ready-made MongoDB/other adapters until real demand and equivalent isolation/transaction/concurrency evidence. No claim that every datastore supports atomicity. |
| Arbitrary attribute mutability | Schema metadata and PATCH engine understand protocol characteristics. Executable custom extension/resource descriptors accept bounded readWrite/default/no-uniqueness attributes; unsupported characteristics fail at construction. Core identity protections exist. | DEFER configurable built-in mutability and executable immutable/readOnly/writeOnly/returned/uniqueness/reference semantics. R6.11 remains bounded/partial here; no discovery-only promotion. |
| Lifecycle hooks | Explicit lifecycle timestamp mapping, bounded User profile map_write, after_write, mutation journal, deprovision guard and host policy. Same-pool rollback evidence from Patch A/C. | ALREADY COVERED for supported paths. DEFER generalized arbitrary read/write transformations, related model updates and independently committed/external hooks. Never promise rollback of external side effects. |
| Embedded extension parity | Dedicated executable custom types/extensions and enterprise attributes; embedded mapped core/profile only. | DEFER embedded enterprise/custom resource support until a concrete mapping and scope contract exists. |
| Group externalId and extended profile | Low-level wire supports optional Group externalId; Rails reference mapping lacks it. User profile is bounded, not complete RFC core schema. | DEFER until provider/customer requirements, with independent schema, filter and PATCH evidence. |
| General filter/PATCH/Bulk flags | Bounded adapter-specific behavior exists, but global discovery remains conservative; scale options enable sort/ETag and cursor only when configured. | KEEP conservative claims. No blanket conformance or enablement merely for parity. |
| Password provisioning | No password store or changePassword support; optional narrow Okta create-password compatibility behavior is separate. | REJECT password handling as default scope; revisit only with explicit security design and product requirement. |

## Verification gates

- Permanent R6ParityBoundaryTest exercises actual Rack HTTP boundaries without Rails/ActiveRecord: accepted JSON media types, unsupported MIME, duplicate keys, invalid Unicode, oversized bodies, unrecognized fields, credential scheme rejection, advertised auth scheme, stable identity and unsupported executable schema characteristics.
- Existing authentication, Rack transaction, schema, PATCH and property-based tests remain required. Memory fixture is only a transport/adapter witness, not a production database implementation.
- Patch A evidence: preflight 49430960695 and merged PR 32; bounded schema, resource and lifecycle acceptance.
- Patch B evidence: preflight 49431835149 and merged PR 33; actual mapped business tables and generator acceptance.
- Patch C evidence: preflight 49433816106 and merged PR 34; common contracts, write races, real reload and synthetic comparative benchmark. Scimitar native membership repeat failure is configuration-specific; batch resolver passes.

## Follow-up triggers, not implementation commitments

1. A real provider cannot supply the supported MIME or authentication scheme: capture a redacted failing fixture, threat model and explicit compatibility policy first.
2. A non-ActiveRecord consumer requests a maintained adapter: require storage-specific scoped uniqueness, transaction and rollback tests plus operational ownership.
3. A customer needs configurable mutability or richer mapping: design one executable schema contract covering create/PUT/PATCH/read/filter/discovery, with no weakening of immutable identity, scope or required attributes.
4. A customer needs embedded extensions: verify mapping ownership, transactional consistency and discovery before advertising.

## Closure boundary

R6.13 can close as an evaluation even though deliberately deferred features remain open. No additional runtime feature, gem release, security certification or independent review is implied. R6.11 arbitrary mutability, R6.12 CRMable production performance, R6.19 human DX study and R6.3/R6.4 CRMable integration are not closed by this decision record. R5 release blockers remain independent. Ephemeral verification of this candidate is required before opening its PR.
