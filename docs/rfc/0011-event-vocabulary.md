# RFC 0011: Versioned provisioning event vocabulary

Status: Proposed local draft, pending review

Scimable owns the meaning and shape of provisioning events, not the audit database, event delivery or host transaction. The immutable `Scimable::Event` value object is intentionally separate from `Provisioning`; no callbacks or automatic publication are installed by this change. Event names are internal framework names, not standardized SCIM protocol fields.

## Vocabulary and semantics

- Committed mutations: `scimable.user.created`, `.updated`, `.activated`, `.deactivated`, `.deleted`; `scimable.group.created`, `.updated`, `.deleted`, `.member_added`, `.member_removed` (each suffix uses the corresponding full resource prefix).
- Non-committed observations: `scimable.provisioning.attempted`, `scimable.provisioning.failed`, `scimable.authorization.denied`, `scimable.authentication.rejected`.
- Each type has a fixed outcome and permitted resource/operation combinations. A completed no-op is not automatically a resource-change event. The host must derive actual transitions from its authoritative state, not assume a PATCH always changes something.
- A failure or denial may have no target resource reference (for example a rejected create). Unknown authentication has no authenticated scope, actor, target or operation in version 1; no untrusted tenant selector is accepted as identity. There is no general success event for reads in this draft.

## Envelope v1

Required event ID, correlation ID, UTC timestamp, type and outcome; scoped events carry authenticated `Scope`, opaque actor reference, resource type, operation and optional/required target reference according to event type. Committed mutations require a target reference. `to_h` returns a new hash with a nested scope hash, a six-fractional-digit UTC ISO8601 timestamp, and symbol keys/enumerations. Identifiers are bounded ASCII tokens (1-128 characters, alphanumeric first, then alphanumeric or `.`, `_`, `:`, `-`). This is a proposed internal envelope, not a restriction on the host's underlying identifier formats or SCIM resource IDs. Hosts may map those to opaque references. The event does not create IDs or choose a hashing or pseudonymization scheme.

There is no unrestricted payload, details hash, credential or exception field. The format validation does NOT prove identifiers are non-sensitive: the host must supply safe opaque references and classify scope keys before serialization or sharing. Never put bearer tokens, email, raw SCIM documents or unrestricted exceptions in the envelope. Retention, access control, redaction, key management and storage are host policies.

## Host integration boundary

A host may consume an Event through a callable that accepts one event object (for example a local CRMable provisioning audit service). It may use Audited/PaperTrail for model changes, a domain journal for failed requests, or other infrastructure. This draft defines no mandatory sink, persistence library, global subscriber, job, delivery retry, or configuration API.

The `committed` outcome is a trusted host assertion, not proof of transaction commit. Construct the committed event only for a known successful transaction (e.g. an after-commit observation); if using a durable audit row in the same transaction, the host must ensure that row cannot be observed as committed until the business transaction commits. Do not send an irreversible external event from an open transaction. An adapter returning normally does not prove the outer transaction committed. After-commit publication alone does not guarantee durable delivery. Failure/denial audit is a separate host concern and must not resurrect a rolled-back success event.

Deduplication, unique IDs, order, event delivery, retry, correlation propagation and audit durability are not guaranteed by this value object. No audit completeness or automatic event emission is claimed. These guarantees belong to subsequent adapter contracts and host integration tests. No changes to existing HTTP routes, dependency declarations or CI are made by this RFC.
