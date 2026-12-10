# F11.4.1 - Executed cross-checker evidence and database witnesses

## Verified checker result

Head 0f5cdfa95ed6626707273a76577509da8533bbab, TLC run 48671259986
conclusion success. Artifact 16467601529 was downloaded via the GitHub
connector and locally hashed:
327fb1dc1f22196874aee158b4bfed05fc5618661236f3ede3a46f7748fc839b
(matches the workflow artifact digest).

Eight finite models, 19 named invariants passed. Original unbounded
Dispatch remains excluded; DispatchFinite covers authorizedDispatch only.

| Negative control | TLC | Apalache trace |
| --- | --- | --- |
| stale_write | violation_untraced | 5 states / 4 transitions |
| duplicate_effect | violation_untraced | 6 states / 5 transitions |

Inspected actual ITF states: stale_write ends with both bob and carol
committed but carol absent from members. duplicate_effect ends committed,
attempts=2, durableKey=true, effects=2. TLC did not export a trace.
Neither checker establishes production implementation correctness.

At the previous head, PostgreSQL witness, reference acceptance, original
Quint/Apalache and dependency audit passed. Main CI was still running at
the first inspection.

## Database fixture

Six focused tests in experiments/postgresql/commit_ambiguity_witness_test.rb
exercise the existing reference transaction boundary with separate disposable
RLS-protected receipt/effect tables:

- Commit then discard response; retry same scoped key and payload.
- Rollback between effect and receipt, and after receipt.
- Close connection before COMMIT (not an actual mid-COMMIT network fault).
- Same key/different payload rejected; independent tenant/directory scopes.
- Deliberate duplicate effect with deduplication disabled.
- Two concurrent deliveries of the same key.

Uses an atomic receipt and counter in the same PostgreSQL transaction.
Reference transaction serializes writes by directory; no claim about
arbitrary host implementations, concurrent delivery without that lock,
external side effects, SCIM idempotency-key standards or exactly-once delivery.
Payload is a fixture string; a production receipt contract would need
canonical request binding, actor/operation/resource scope, expiry policy,
authorization and retention decisions.

The new tests are wired into F11 PostgreSQL concurrency witness CI.
Execution of this new increment is pending. No production changes,
main edits, automatic retries, merge or publication.
