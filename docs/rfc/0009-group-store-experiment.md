# RFC 0009: Storage-neutral group provisioning

Status: Draft, local only

## Decision

Keep the Scimable gem focused on SCIM semantics and enforceable integration contracts. The new internal `Scimable::GroupChanges` computes immutable group replacements and ordered patches from normalized commands, using the scoped `GroupMemberships` planner. It does not open transactions, allocate IDs, write records, resolve roles, revoke sessions, or parse wire-format PATCH. The caller supplies a trusted, scoped current snapshot and resource ID, and owns the complete read/resolve/write transaction. No group HTTP route or discovery capability is added in this checkpoint.

The existing memory fixture remains under `experiments/scimitar` to exercise the provisioning dispatcher and scope checks without a database. Reject unknown keys, nested batches, empty patches, invalid member references and mixed replacement/incremental mutations. Validate all operations before publishing a new snapshot. A late invalid operation leaves the input snapshot unchanged. The 100-operation bound is an experimental policy, not an advertised SCIM limit. The command format and class name are not a stable public API.

## Host implementation

The relational persistence, identity lifecycle, audit journal, transactional outbox/inbox and tests from checkpoints v3–v6 are staged under `examples/crmable`. They are host-side learning examples, not Scimable runtime features. See `examples/crmable/PLAN.md` and the preserved experiment history. The duplicate small group-store wrapper lets that example eventually move to a separate repository using `require "scimable"`; the actual change semantics are shared in the gem. No example creates a production schema or installs a new dependency into Scimable.

## Remaining Scimable work

1. Design host adapter contracts and reusable contract tests for scoped snapshots, persistence atomicity, failures and capabilities.
2. Implement and verify Group wire-format semantics and errors against Scimitar after explicit approval to change HTTP API; advertise only tested features.
3. Define SCIM-specific activity/audit event semantics, without imposing storage or delivery. Verify authentication adapters and Entra/Okta interoperability with real test evidence.
4. Review release boundaries, package contents and target CI coverage. No runtime-specific compatibility claims from the reference example.

## Checkpoint v8

The initial opt-in normalized group adapter contract and reusable Minitest scenarios are implemented locally; see RFC 0010. The contract runs unchanged against the memory fixture and the SQLite reference fixture. It is not yet a wire protocol or production security certification.
