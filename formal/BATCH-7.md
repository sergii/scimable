# Batch 7: extraction readiness and evidence hardening

Local Ruby 3.3.8, Quint 0.35.0. Quintable alpha3 rejects duplicate JSON keys,
unsupported values, invalid action registries, inconsistent declared state
variables and bad state indices before executing handlers. Eleven core tests
(40 assertions) and four Lean audit tests (11 assertions) passed. Extracted
the 12-file subtree into an independent local Git repository and ran the
installed-gem acceptance: 8 fresh counter traces, 88 states, all 80 picks,
and a detected injected error. No runtime gem dependencies added.

A standalone Ruby 3.3/3.4/4.0 CI template and release checklist are included
in the subtree. It is a preparation artifact, not a running standalone CI or
published gem. Preserve the inherited MIT notice. Name availability remains
unconfirmed.

The unified report now validates the complete set of source hashes and
includes hidden standalone CI files and toolchain scripts. The seven-model
local MBT suite passed after the parser changes. The first combined run hit the
local tool execution timeout before report publication. A repeat finished with
all evaluated gates passing, 54 source hashes, and 45 validation assertions.
Removing one source hash from the report failed the validator (exit 1). Remote unified CI
48469307941 failed because the runner used Java 17, while Apalache requires
Java 21 (class version 65). The earlier Lean checks passed in that run.
Configure Java 21 explicitly in both verification workflows; latest remote
validation is pending.

Veil bootstrap run 48468942351 was still building at review time; no
workspace artifact available. No model proof claim. Independent Lean
reference proofs and the earlier successful bounded checks remain separate
evidence. No production code changes.
