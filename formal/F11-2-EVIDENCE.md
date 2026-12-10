# F11.2/F11.3 - First TLC execution and deterministic database witness

First TLC workflow run 48668894505, head 8bf77b236219d040ba75ffd40e14c78ce281b724,
tested merge f81dd1d79dd1cbf6295e18e7d095abdac7321a58. Downloaded artifact
16465972901 through the GitHub connector and verified ZIP SHA256
23f45d0f01da2d819b5b95ec8c4ad55f8ed7e2894fc3f87cc243b3fa20bd4bda against the
workflow log. Quint 0.35.0, Java 21, verified Quint executable digest
97168714b661bda7383383f1104e1482d2fc5bda245ac8f49d292c17464c0b39.

| Model | Status | ms |
| --- | --- | ---: |
| dispatch | not evaluated (timeout, exit 124) | 180016 |
| group_plan | passed | 3650 |
| authentication | passed | 3585 |
| active_lifecycle | passed | 3535 |
| patch_atomicity | passed | 3722 |
| tenant_isolation | passed | 3903 |
| concurrent_membership | passed | 3696 |
| stale_write | structured violation, exit 1; trace missing | 3683 |

Six models and 14 properties passed, including three new properties. Raw
stale_write.json reports stage verifying, errors [], status violation,
invariants [noLostUpdate], message "found a counterexample", main
ConcurrentMembership. It does not contain a trace, so the strict runner
correctly marked the negative control not evaluated. No TLC state counts
or trace length claimed for this run. The old Apalache workflow passed.

Dispatch has three unbounded incrementing write counters, so it is not
appropriate for exhaustive finite-state enumeration. DispatchFinite
saturates those counters at one; actions and authorizedDispatch do not
depend on their magnitude. This is a finite abstraction for that property,
not equivalence of all counter-related properties. Original model and
Apalache gate unchanged. The new runner requests a separate ITF trace;
actual TLC compatibility and negative-control replay remain open.

The independent Python oracle was executed locally: 13 safe states,
27 edges including idle, no violations; 14 stale-write states, 28 edges,
one invariant violated with a shortest four-action counterexample.
Reproduce: python3 formal/oracles/reference_membership.py

F11.3 starts with two PostgreSQL witnesses: two distinct sessions read the
same initial membership and deliberately overwrite with stale sets; the
positive witness uses the real reference adapter and verifies an actual
blocking relationship via pg_blocking_pids before releasing the first
transaction. The reference host already serializes writes at directory
scope via pg_advisory_xact_lock. No production code changed. Ruby syntax
check passed locally; PostgreSQL not installed locally, so execution is
pending the separate CI workflow. No host bug or production guarantee
claimed. PR remains draft.
