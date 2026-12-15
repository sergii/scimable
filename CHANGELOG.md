# Changelog

## Unreleased (0.0.1.alpha1)

- Scoped authentication, authorization, Users, Groups and Discovery Rack endpoints.
- Bounded PATCH, projection, search, optional profiles and Enterprise attributes.
- Native adapter snapshots, bounded list contracts and principal-based dispatch.
- JSON Unicode validation and sanitized error reporting.
- Core, Rack, Rails, model-based and property tests; isolated mutation and PostgreSQL acceptance experiments.

- Unified Rack Application, optional static tenant/directory binding and credential-attested compatibility profiles.
- Optional host mutation unit of work with eager response preparation; PostgreSQL reference transaction acceptance.
- Offline gem archive verification against trusted lockfiles and explicit release security gates.

### Five-batch implementation

- Batch 1 (#7): unified Rack, trusted scope/profile binding, mutation transaction boundary and supply-chain checks.
- Batch 2 (#8): native schema registry, bounded schema-aware filter and PATCH, reference HTTP adapters and computed discovery.
- Batch 3 (#10): optional Rails Engine, resource DSL, scoped ActiveRecord storage, generators and CRMable example.
- Batch 4 (#11): optional opaque/JWT credential verification, pinned directory profiles, collision/deprovision guards, rate/IP boundaries, metadata journal, optional outbox contract and bounded verification.
- Batch 5 (#13): opt-in ETags, mapped sorting, forward cursor pagination, experimental Bulk, bounded group queries, inspector, enrolled-request replay and outbound transport contract.

### Developer experience

- Default fresh installs generate application-owned namespaced `Scim::*` models over unchanged tables; existing explicit model mappings remain supported. Conflicting legacy/custom layouts require manual review.

- Add an explicit `Scimable::RailsIntegration.dedicated` convention helper for generated storage models; existing configurable resource DSL and Rack contracts remain unchanged.

### R6 integration and parity

- Scoped enterprise User persistence, bounded executable custom extensions and custom resource types, mapped filters and PATCH, explicit lifecycle hooks and timestamp mappings (PR #32).
- Dedicated default and explicit Embedded per-mount configuration, PORO or model mapping, mode-specific generators and doctor (PR #33).
- Shared scope, atomicity, write contention and fresh Rails reload tests; reproducible four-profile comparative benchmarks and descriptive DX inventory (PR #34).
- Remaining parity decision record and transport boundary regressions (PR #35).
- Opt-in immutable scalar User profile attributes in mapped transactional Rails storage; default mapping behavior unchanged. No general arbitrary mutability, write-only or uniqueness policy.

### Provider and comparison evidence

- Live Okta user and direct Group lifecycle verified with independent HTTP readback in CRMable; narrow provider-specific Group PATCH fixes (#21, #22).
- Native comparative acceptance (#23, #24): 28 scenarios per configured profile on SQLite and PostgreSQL, including Scimable, Scimitar and Scimaenaga. Optional scale features explicitly enabled for Scimable.
- Live missing/invalid bearer, atomic group rollback and synthetic cleanup verified. Live cross-directory isolation and revocation remain unverified; Entra registration unavailable.

Not published. All five batches merged; production host acceptance, independent security review and publication gates remain open. See [release gates](docs/roadmap/release-gates.yml).
