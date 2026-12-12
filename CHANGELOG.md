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

Not published. All five batches merged; real provider and production host acceptance, independent security review and release gates remain open. See [release gates](docs/roadmap/release-gates.yml).
