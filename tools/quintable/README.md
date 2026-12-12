# Quintable (experimental)

Independent Ruby toolkit for offline replay of Quint MBT traces and auditing
reviewed Lean reference theorems. Not affiliated with Quint. No SCIM or Rails
runtime dependencies. Not published. Ruby 3.3 or newer.

## Replay

Pass explicit named actions and a state observer to `Quintable::Replay`.
Use a fresh implementation per trace. The observer returns decoded Ruby values
with the original model variable names. Maps and records become Hash, tuples
and lists become Array, sets become Set, big integers become Integer. Sum types
remain records; `Some` picks are decoded and `None` picks are omitted. Unknown
ITF tags, duplicate JSON keys, inconsistent declared variables and invalid
state indices fail before any action executes. This is a projection, not a lossless
ITF codec. Snapshots in diagnostics must contain synthetic data only.

## Standalone acceptance

Run `ruby test/quintable_test.rb` and `ruby test/lean_audit_test.rb` without
Quint. With the verified Quint 0.35.0 executable available, run
`bash script/verify-standalone /absolute/path/to/quint`. It builds the gem,
installs it in an isolated temporary GEM_HOME, generates fresh traces from a
non-SCIM counter model, and replays them using only the installed gem. The
script checks an injected faulty counter as a negative control.

## Verification evidence (experimental)

`require "quintable/verification"` normalizes the observed Quint 0.35.0
structured output for TLC or Apalache, without installing or running a checker.
Pass the expected module, exact invariant names, backend, process exit code,
raw result JSON, and optional ITF JSON to `Quintable::Verification.classify`.
Apalache requires an explicit positive `max_steps`; TLC must omit it.

Statuses: `passed`, `violation`, `violation_untraced`, `not_evaluated`.
A violation without an exported ITF never counts as a trace. An initial-state
violation may have a one-state ITF. The classifier checks shape, declared
variables, indices and bound, not the truth of transitions or invariant
violations. The caller owns process execution, artifact identity, model hashes,
toolchain provisioning and policy. No claim of production proof.

Run `ruby test/verification_test.rb` to exercise the contract offline.

## Lean audit

`require "quintable/lean_audit"` provides an optional auditor for explicitly
named theorems from a trusted, reviewed Lean source. It requires a separately
installed Lean executable. It does not prove Ruby code, translate Quint,
validate arbitrary untrusted proof source, or install external tools.

Keep domain models, toolchain provisioning, and domain-specific evidence
outside this library. No automatic network installation. Compare with
`quint_driver` before expanding beyond replay; do not reimplement its Ruby
evaluator or Hegel engine without a demonstrated need.
