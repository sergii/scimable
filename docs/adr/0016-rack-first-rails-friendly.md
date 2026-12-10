# ADR 0016: Rack-first, Rails-friendly integration

Status: Proposed in Batch 1; Rails integration remains future work.

## Decision

Keep the protocol core independent of Rails and storage. Rack is the canonical HTTP transport. A unified `Scimable::Rack::Application` composes the existing resource and discovery endpoints at one mount point, with one credential verifier and explicit per-resource and discovery policies. Individual endpoints remain supported during the alpha. No protocol semantics or persistence ownership move to the router.

A future optional Rails Engine provides initialization, generators, tasks and integration with the Rails lifecycle. It delegates HTTP behavior to the Rack application rather than duplicating controllers. ActiveRecord adapters and resource mapping helpers remain optional. Preserve the host trust boundary in ADR 0015: authentication implementation, identity lifecycle, transactions, scoped storage and audit durability are host responsibilities.

Do not make Rails a runtime dependency of `scimable`. Decide the final Rails package and namespace after a working integration in CRMable. The existing `Scimable::Rails` compatibility alias refers to `Scimable::Rack`; do not silently replace it with an engine namespace. Plan an explicit migration or use a non-conflicting namespace.

## Consequences

- One protocol implementation and explicit mounting at arbitrary Rack prefixes.
- Existing direct endpoint APIs remain available; one-root mounting is additive.
- A configured reverse group projection path must match the actual root mount. Mismatches fail closed.
- No claim of framework-independent production readiness without host acceptance.
- Separate integration packages are an option, not a commitment to multiple releases now.
