# RFC 0035 - Explicit active lifecycle policy

Status: implemented in the local alpha candidate; generic PATCH discovery remains false.

RFC 7643 sections 4.1.1 and 7 describe `active` as an optional administrative
status whose meaning is defined by the service provider. RFC 7644 section
3.5.1 allows providers to decide how omitted read-write attributes are handled.
An omitted PUT `active` previously defaulted to true; this could inadvertently
reactivate a suspended user. Normalize omission as absence of a write intent.
The host reads the previous assignment and applies `UserWire.apply_replacement`
in the same transaction as persistence. This is a changed alpha adapter
contract, not a separate unlocked fetch followed by a write. All other omitted
writable fields still clear. Explicit true/false remain subject to host policy.

Default profile: POST missing active defaults to true as before; returned
snapshots require a boolean; null is rejected and PATCH remove returns
mutability. This known divergence remains visible. Opt-in profile
(`allow_unassigned_active: true`): host explicitly supports an unassigned status;
POST omission/null, PUT explicit null, PATCH remove and PATCH add/replace null
clear the assignment. PUT omission preserves it. Returned snapshots omit the
key rather than representing it as null. Missing must never be interpreted as
permission to log in or reactivate an account. Host policy and login enforcement
remain outside Scimable; this option is not suitable for non-nullable models or
models defaulting absent status to true. Both apply helpers require the same
opt-in as the endpoint. The host remains responsible for persistence, policies,
atomicity and rejecting invalid final state before commit.

Capability decision: do not advertise general PATCH as supported based only on
an adapted test suite. Bounded paths remain available and documented; arbitrary
filtered paths, schema-qualified paths and other general grammar are incomplete.
The test-only diagnostic exposes the upstream checkers without changing the
shipped capability declaration. Keep default, optional and raw reports separate.

Sources: https://www.rfc-editor.org/rfc/rfc7643.html#section-4.1.1 and
https://www.rfc-editor.org/rfc/rfc7644.html#section-3.5.1.
