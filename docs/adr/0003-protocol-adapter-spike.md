# ADR 0003: Evaluate Scimitar behind an optional boundary

Status: Proposed

## Decision

Prefer Scimitar for the initial protocol spike, using its storage-agnostic resource controller where feasible. Keep the host application and provisioning policy independent of the chosen protocol engine. The core gem remains dependency-free until request-level and security gates in RFC 0003 are met.

## Consequences

The isolated experiment may have its own Gemfile and CI job. Its dependency choices do not imply supported versions for the published gem. No database architecture or public adapter API is selected. If the lower-level seam cannot support safe scoped operations, revisit the decision rather than overriding internals or weakening authorization.
