# F11.5 - Quintable verification evidence boundary

Previous head 6f23865c6e3c64fbc72b9ccb8a51a87470cdc4c2:
all six workflows completed successfully. PostgreSQL witness run 48671853927:
2 tests / 10 assertions (membership) and 6 tests / 32 assertions
(commit ambiguity), no failures, errors or skips. TLC run 48671854052,
Quint run 48671853961, CI 48671853938, PostgreSQL reference acceptance
48671853939, dependency audit 48671854006 also passed.

New optional Quintable::Verification.classify normalizes observed Quint
0.35.0 result and ITF envelopes. It distinguishes TLC explicit-state
checking from bounded Apalache checking (explicit depth required), pass
from traced and untraced violation, and unevaluated results. It rejects
malformed/mismatching JSON, duplicate keys, unexpected trace on success,
inconsistent trace lengths, invalid ITF variable declarations or indices,
unsupported ITF values, and traces exceeding the requested bound. An
initial-state violation can have a one-state witness.

The F11 runner delegates classification to this library and retains domain
model selection, process execution, hashes and negative-control policy.
The library does not execute or install checkers, independently validate
transitions, authenticate evidence, or prove production behavior. Model
and executable identity remain caller responsibilities. The external
process adapter is deliberately not generalized until another consumer
demonstrates the need.

Ten focused classifier tests added to the TLC workflow and standalone
acceptance script. At head 0178f0d95ee325694fa5cf4d6ebd2c095cd4ebda,
TLC run 48672632335 passed the syntax and classifier-test step; full
checker execution and other latest-head gates were not yet confirmed.
No production changes or publication. PR #9 remains draft.
