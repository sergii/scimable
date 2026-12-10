# F11.1 - Explicit-state verification and host concurrency

Independent formal-verification track. Do not renumber or modify protocol
development batches 01/02. Base is main; no production or shared reporting
changes in this increment. Do not merge until the parallel track is reconciled.

## Baseline and hypothesis

Batch 4 reports Apalache depth 5 on six models and twelve properties.
TLC can enumerate finite reachable states without that step bound. Quint
0.35.0 is pinned by the existing toolchain. TLC support was introduced in
Quint 0.31.0. References:
- https://github.com/rafaelfranca/rails-formal
- https://quint.sh/docs/quint
- https://quint.sh/docs/model-checkers

## F11.1 scope

Run TLC against all six existing bounded models and a new finite concurrent
membership model. Two additive PATCH requests read and commit independently;
atomic deltas preserve acknowledged additions. The negative control replaces
the current-state union with a stale-snapshot replacement. This models a
host transaction contract, not a bug established in the gem or PostgreSQL.
A local independent Python breadth-first exploration of the same transition
rules (including idle self-loops) found 13 reachable safe states, 27 outgoing
edges and no invariant violation; the stale-write variant had 14 reachable
states, 28 edges and a four-transition counterexample: read Bob, read Carol,
commit Bob, commit Carol. This is reference-model evidence only, not TLC,
Quint typechecking or implementation replay.

Local environment: Ruby 3.3.8, OpenJDK 21; Quint unavailable, GitHub DNS
blocked. Actual TLC results are not evaluated. The experiment runner uses
the existing Apalache structured-output contract conservatively as an initial
candidate; TLC output parity must be confirmed against the raw artifacts.
A mismatch, timeout, missing result or failed negative control never passes.

Reproduce on a connected Linux x86_64 host:
    bash script/quint-toolchain fetch
    ruby script/run-quint-tlc-experiment "$(bash script/quint-toolchain path)" /tmp/scimable-tlc-f11

## Independent follow-ups

- F11.2: validate actual TLC output schema, record backend versions, complete
  state counts, search depth, elapsed time and raw counterexamples; compare
  identical model hashes and properties with Apalache.
- F11.3: PostgreSQL reference-host witness with two independent connections,
  deterministic barriers, atomic delta/row locking and stale-write control.
- F11.4: model commit ambiguity, retries, rollback, and deactivation races.
- F11.5: propose Quintable backend/evidence adapter only after compatibility
  is established; retain independent checks and no runtime dependencies.

Never treat model verification as proof of production Ruby or host storage.
