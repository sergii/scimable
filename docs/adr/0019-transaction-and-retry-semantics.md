# ADR 0019: Transaction and retry semantics

Status: Proposed; a public unit-of-work API is not yet approved.

The host owns persistence and transaction boundaries. A future adapter/unit-of-work contract must permit scoped lookup, invariant validation, mutation, response snapshot validation and serialization, and optional durable audit/outbox insertion before the outermost commit. A success response is returned only after that commit succeeds. An exception in any precommit step must cause rollback, not merely a sanitized HTTP error. Existing adapters that return after committing cannot provide this guarantee; retain and document the limitation until migrated.

Do not execute irreversible external side effects inside a transaction. Do not automatically retry an ambiguous commit outcome. A lost HTTP response after a successful commit is still possible. Unique constraints and deterministic 409 conflict mapping prevent duplicate identities but do not provide exact response replay. Optional idempotency keys need scope, operation, request fingerprint, retention, concurrent-request semantics and replay policy; never log raw keys or payloads.

ETag/If-Match concurrency is independent of POST retry safety. Version checking and writes must be atomic. Future Bulk processing must preserve RFC 7644 section 3.7 partial outcomes and dependencies; no global rollback that undoes reported successful operations.

Acceptance: malformed adapter snapshot, JSON serialization failure, audit failure where mandatory, commit failure, lost response, concurrent duplicate POST, concurrent conditional writes, rollback and safe error reporting. Distinguish reference tests from real host evidence.

## v3 clarification: concurrency, replay and deferred Bulk

GA requires verified duplicate prevention and atomic conditional mutations with ETags. Define version changes for all representation-affecting writes, check If-Match in the same unit of work as mutation, and map stale preconditions to 412. Exact POST response replay is explicitly post-GA and optional. An idempotency record must be unique by trusted tenant/directory, authorized client or actor namespace, operation/target and key. Store the canonical request fingerprint as a comparison field, NOT part of that unique key: a reused key with a different fingerprint must be rejected, not treated as a new operation. Reauthorize replay, define in-flight contention, expiry and atomic response persistence. Treat stored responses as sensitive data; minimize and protect them. No exactly-once network delivery claim.

Bulk is explicitly post-GA. RFC 7644 §3.7 permits reordering only if client intent and equivalent stateful outcomes are preserved, including same-resource dependencies and failure thresholds. A topological sort alone is insufficient because §3.7.1 requires attempting circular-reference resolution before returning a conflict on failure. Define bounded cycle handling and resource-type support; do not globally roll back operations already reported as successful. Do not advertise Bulk before its acceptance passes.

References: [RFC 7644 §3.7](https://www.rfc-editor.org/rfc/rfc7644.html#section-3.7), [§3.7.1](https://www.rfc-editor.org/rfc/rfc7644.html#section-3.7.1), [§3.14](https://www.rfc-editor.org/rfc/rfc7644.html#section-3.14).
