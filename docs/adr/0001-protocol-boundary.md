# ADR 0001: Keep protocol and application policy separate

Status: Accepted for initial scaffold

## Context

SCIM 2.0 defines resource schemas and HTTP operations (RFC 7643 and RFC 7644). A protocol implementation cannot determine a host application's business access policy.

## Decision

Keep the library independent of authentication and persistence frameworks at bootstrap. Evaluate existing protocol implementations, including Scimitar, rather than implementing SCIM from scratch. No external runtime dependencies are selected in this PR. Host applications must make their own authorization and lifecycle decisions.

## Alternatives

- Implement SCIM from scratch: avoid unless evidence demonstrates existing libraries cannot satisfy requirements.
- Require a specific identity server or ORM: defer; unnecessary for foundational primitives.
- Use a managed provisioning service: evaluate separately where appropriate.

## Consequences

The initial gem does not expose SCIM endpoints and is not a production provisioning server. An adapter proof of concept is required before introducing a protocol dependency.
