# ADR 0021: Audit and event delivery

Status: Proposed; no mandatory audit storage or queue dependency.

Default events contain only bounded metadata: event type, outcome, opaque actor reference, authenticated tenant/directory when known, resource identifier when appropriate, status, SCIM error type, correlation reference, duration and allowlisted changed attribute paths. Paths may themselves contain values (for example a filter); emit canonical schema paths without predicates or user-supplied fragments. Treat identifiers as potentially personal data. Never emit credentials, passwords, raw payloads, arbitrary exception messages or attribute values. Do not invent scope for unauthenticated failures.

Distinguish attempted, denied, failed, committed and delivered. An adapter return is not proof of a commit. Durable mandatory audit and mutation must share a documented atomic consistency boundary. A transactional outbox is an optional host contract for reliable external effects: persist event with mutation, deliver at least once with stable event identity, retries, deduplication and recovery. No exactly-once guarantee. Enqueue-after-commit alone has a crash window; a same-database queue is only atomic if the enqueue actually participates in the same transaction.

Payload capture is not part of the default or GA scope. If separately approved later, require strict field allowlisting, encryption, access controls, retention/deletion and privacy review. Account linking remains host-owned and defaults to conflict, not automatic linking based on email or domain. Session revocation and alerts do not prove account ownership.

Acceptance: redaction/metadata validation, rollback without committed events, durable commit plus event, crash/retry/replay, no invented scope and duplicate delivery handling.
