# ADR 0022: One protocol engine, explicit integration modes

Status: accepted design direction for R6; implementation pending.
Baseline: 7163625ea79e38921f6b3a7dabe9c876c9ce80ef.

## Decision

Retain the Rack-first protocol engine and existing host trust boundaries (ADR 0016, 0018, 0019 and 0021). Offer two Rails integration modes: dedicated (default for new installs) and embedded (explicit opt-in). A custom Rack adapter remains available via the existing low-level API; it is not a third Rails adapter that must be built now. Both modes can serve enterprise applications. Do not use "enterprise" as a security tier or "rails" as a synonym for embedded.

Mode selects storage/mapping and generator behavior, not authentication, authorization, protocol semantics or security level. Configure mode per built mount, not by mutable global state consulted during a request. A Rails initializer can provide an app default. Explicit model classes and collaborators remain required; unknown/mismatched modes fail closed. Never infer a mode from user-controlled data.

Dedicated models remain app-owned plain ActiveRecord classes with namespaced defaults Scim::Directory, Scim::User, Scim::Group, Scim::Membership and unchanged table names. Embedded may use a declarative mixin or independent resource mapping objects against existing application models. Both declarations compile to the same adapter contract. Do not add automatic callbacks, auto-linking, routes, credentials or arbitrary attribute exposure.

Schemas, resource definitions, mapping, storage and lifecycle reconciliation are separate concerns. No second protocol engine, no Rails dependency in core, no automatic migration between modes. The current dedicated helper, explicit configure/resource and Rack APIs remain valid. Existing Scimable::Rails alias retains meaning.

## Consequences

- Embedded storage requires explicit scoped relation/reference resolution, identity binding, unique constraints and atomic mutation ownership. A generic mixin cannot prove host database invariants; reject unsupported configuration rather than downgrade guarantees.
- Dedicated reference storage retains composite scope constraints. CRMable demonstrates identity links, access grants and reconciliation; the gem does not own application accounts, teams, roles or delivery.
- Public mode DSL and generator syntax are proposals until acceptance passes. No implication that embedded or arbitrary resources exist today.
- Different mounts may choose different modes only if independently configured and isolated. Switching modes in a deployed mount needs an explicit data/identity migration and security review.
- Scope and acceptance sequence: [RFC 0040](../rfc/0040-integration-modes.md) and [R6 roadmap](../roadmap/r6-integration-and-parity.md).
