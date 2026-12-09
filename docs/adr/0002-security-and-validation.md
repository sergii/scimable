# ADR 0002: Explicit security boundaries and verification

Status: Accepted for initial scaffold

## Decision

Provisioning operations must eventually be bound to a verified, authorized directory scope. Missing scope fails closed. The initial immutable Scope value object represents opaque identifiers only; it is not a credential, proof of authentication or authorization decision.

Future changes exposing provisioning operations must include tests for unauthorized requests, cross-tenant access, replay, concurrency, deactivation and sensitive-data leakage. Do not expose credentials, tokens or personal data in diagnostics. Host application policy and audit retention remain host responsibilities.

Use synthetic fixtures only. Run syntax checks before unit tests and package build. Provider compatibility requires interoperability evidence beyond unit tests.

## Consequences

No production readiness or protocol conformance claim can be made from this scaffold. A release requires security review, dependency review and an explicit licensing decision.
