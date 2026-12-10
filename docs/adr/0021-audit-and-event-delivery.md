# ADR 0021: Audit and event delivery

Status: Proposed; no mandatory audit storage or queue dependency.

Default events contain only bounded metadata: event type, outcome, opaque actor reference, authenticated tenant/directory when known, resource identifier when appropriate, status, SCIM error type, correlation reference, duration and allowlisted changed attribute paths. Paths may themselves contain values (for example a filter); emit canonical schema paths without predicates or user-supplied fragments. Treat identifiers as potentially personal data. Never emit credentials, passwords, raw payloads, arbitrary exception messages or attribute values. Do not invent scope for unauthenticated failures.

Distinguish attempted, denied, failed, committed and delivered. An adapter return is not proof of a commit. Durable mandatory audit and mutation must share a documented atomic consistency boundary. A transactional outbox is an optional host contract for reliable external effects: persist event with mutation, deliver at least once with stable event identity, retries, deduplication and recovery. No exactly-once guarantee. Enqueue-after-commit alone has a crash window; a same-database queue is only atomic if the enqueue actually participates in the same transaction.

Payload capture is not part of the default or GA scope. If separately approved later, require strict field allowlisting, encryption, access controls, retention/deletion and privacy review. Account linking remains host-owned and defaults to conflict, not automatic linking based on email or domain. Session revocation and alerts do not prove account ownership.

Acceptance: redaction/metadata validation, rollback without committed events, durable commit plus event, crash/retry/replay, no invented scope and duplicate delivery handling.

## v3 clarification: Rails queue semantics

The recommended durable handoff is an optional host-owned outbox inserted using the same database connection and outer transaction as the mutation. Its relay must tolerate retries and duplicate delivery. A single-database queue can be an alternative only if the enqueue really participates in that same transaction and an enqueue failure causes rollback. Same database server or same database name alone is insufficient. Rails 7.2 uses the symbolic :never setting for immediate enqueue; Rails 8.0/8.1 use false for enqueue_after_transaction_commit. Neither setting proves atomicity by itself. Deferred enqueue or after_commit remains best-effort; a separate queue database does not share the primary transaction. Verify the exact Rails/adapter configuration, rollback and crash behavior. No mandatory queue adapter, outbox table name or Rails dependency is introduced.

References: [Rails 7.2 release notes](https://guides.rubyonrails.org/7_2_release_notes.html), [Rails 8.1 Active Job guide](https://guides.rubyonrails.org/v8.1/active_job_basics.html), [Rails 8.1 ActiveJob::Enqueuing](https://api.rubyonrails.org/v8.1/classes/ActiveJob/Enqueuing.html).
