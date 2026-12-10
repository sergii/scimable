# RFC 0004: Experimental provisioning dispatch contract

Status: Proposed

## Scope

A protocol-neutral dispatcher accepts a credential, operation and resource arguments. It invokes trusted host collaborators in this order: credential-to-scope resolution, request-shape validation, explicit authorization, scoped adapter dispatch. It does not own a database or implement SCIM HTTP semantics.

The scope must come from verified credentials, not from path parameters, query or payload. The authorizer receives the resolved scope and operation arguments and must return true explicitly. The adapter receives the same scope and is responsible for constraining every read and write. Missing or invalid scope and non-true authorization prevent dispatch.

## Experimental operations

List, fetch, create, replace, patch and remove. A remove operation is not a mandate to hard-delete records. Host lifecycle behavior, atomicity, resource versioning, filtering, idempotency, request parsing, redaction and error mapping are intentionally undecided. A resolver failure propagates without calling the adapter; the eventual transport must translate errors safely.

## Verification

Synthetic in-memory fixtures exercise independent scopes, overlapping identifiers, denied operations and attempts to influence scope through resource arguments. They verify the dispatcher contract, not production isolation or SCIM semantics. Real adapters must independently pass negative request-level and persistence tests. The collaborators are trusted, not a sandbox, and must not mutate request arguments between authorization and dispatch.

No application schema or production adapter is included. Public API stability is not promised.
