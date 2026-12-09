# ADR 0004: Resolve scope before authorization and dispatch

Status: Accepted for experimental core

## Decision

Keep the provisioning dispatcher independent of HTTP, Rails, OAuth and storage. Require explicit callable collaborators for scope resolution, authorization and persistence dispatch. Never derive scope from untrusted resource arguments. Deny by default when scope resolution does not return a Scope or the authorizer does not return true.

## Consequences

The dispatcher prevents unauthenticated and denied calls from reaching the adapter, but cannot guarantee the behavior of a trusted host adapter. Production integration requires scope-constrained persistence, transactional authorization where necessary, input validation, secure error handling and independent end-to-end tests. Synthetic fixtures do not prove protocol compliance or production tenant isolation.
