# ADR 0019: Transaction and retry semantics

Status: Proposed; a public unit-of-work API is not yet approved.

The host owns persistence and transaction boundaries. A future adapter/unit-of-work contract must permit scoped lookup, invariant validation, mutation, response snapshot validation and serialization, and optional durable audit/outbox insertion before the outermost commit. A success response is returned only after that commit succeeds. An exception in any precommit step must cause rollback, not merely a sanitized HTTP error. Existing adapters that return after committing cannot provide this guarantee; retain and document the limitation until migrated.

Do not execute irreversible external side effects inside a transaction. Do not automatically retry an ambiguous commit outcome. A lost HTTP response after a successful commit is still possible. Unique constraints and deterministic 409 conflict mapping prevent duplicate identities but do not provide exact response replay. Optional idempotency keys need scope, operation, request fingerprint, retention, concurrent-request semantics and replay policy; never log raw keys or payloads.

ETag/If-Match concurrency is independent of POST retry safety. Version checking and writes must be atomic. Future Bulk processing must preserve RFC 7644 section 3.7 partial outcomes and dependencies; no global rollback that undoes reported successful operations.

Acceptance: malformed adapter snapshot, JSON serialization failure, audit failure where mandatory, commit failure, lost response, concurrent duplicate POST, concurrent conditional writes, rollback and safe error reporting. Distinguish reference tests from real host evidence.
