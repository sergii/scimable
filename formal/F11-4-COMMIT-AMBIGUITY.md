# F11.4 - Commit ambiguity and cross-checker evidence

Previous head 4a1e13d8f2a1b345a1bccc67cd0e08317311a8ae:
- CI 48669859461, dependency audit 48669859238, Quint 48669859029,
  PostgreSQL acceptance 48669859948, and witness 48669859068 succeeded.
- Witness: 2 tests, 10 assertions, zero failures, errors or skips.
- TLC run 48669863711 failed solely because the strict negative control
  required an exported trace. Artifact 16466287846 SHA256 verified locally:
  5c43c946d2cc07085065f7ba35e4e2d50a92dbcdf7a50a663eaebc02b74a3de6.
  Seven finite models, 15 named properties passed. Original unbounded
  Dispatch excluded, not passed. Stale write exit 1, structured violation,
  no ITF despite --out-itf; no TLC trace or state counts claimed.
  Upstream limitation also described at
  https://cljdoc.org/d/org.clojars.aldebogdanov/quint-connect/0.7.0/doc/upstream-quint-verify-backend-tlc-should-write-out-itf-

Evidence v2 separates violation_untraced from violation and requires
independent bounded Apalache trace evidence for each negative control.
No error or timeout can satisfy either gate. An Apalache trace is never
represented as a TLC trace. New workflow and model execution pending.

CommitAmbiguity models a single logical command, stable key and at most
two delivery attempts. Rollback/disconnection before commit and a lost
acknowledgement after commit are indistinguishable to the client. The
durable idempotency key and effect are atomic; replay does not apply the
effect twice. Four named safety properties. Independent local Python
breadth-first exploration of the transition rules: safe 12 reachable
states / 25 edges including idle; mutant (always increment effect) 15
states / 30 edges, atMostOnce fails in five transitions:
beginAttempt, applyCommit, loseAck, beginAttempt, applyCommit.
ackRequiresCommit fails after the additional deliverAck action.
This is an independently enumerated reference, not a Quint run.

The model assumes the caller can identify the same logical command. SCIM
does not generally mandate a standard idempotency key; do not add an
automatic retry or imply exactly-once delivery. No implementation or
database proof. Next witness should distinguish a committed response
discarded by the caller from an actual connection failure during COMMIT;
use a disposable host and atomic receipt/effect fixture, scoped key and
payload binding, compare against duplicate-effect negative control.
No production or main changes.
