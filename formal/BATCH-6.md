# Batch 6: unified evidence and extractable Quintable

Local evidence, 2026-12-10, Linux x86_64, Ruby 3.3.8, verified Quint 0.35.0,
Apalache 0.62.4 and Lean 4.35.0. Targeted partial checkout; not full Rails CI.

## Completed locally

- Full seven-model MBT suite (208 traces / 6,288 states); 19 tests, 1,465
  assertions, zero failures/errors/skips including catalog validation.
- Six-model bounded check, 12 named state properties at depth 5; deliberate
  scope-confusion model violation detected. Evidence validator: 40 assertions.
- Three independent Lean reference theorems and three negative controls;
  Lean evidence validator: 26 assertions. No Quint or Ruby theorem claim.
- Quintable 0.0.1.alpha2: 10 standalone Ruby tests, 26 assertions; isolated
  gem build/install and non-SCIM counter example driven by eight freshly
  generated traces (88 states, 80 picks covering 1, 2, 3). Mutant diverged at
  step 1. No SCIM or Rails runtime dependency. No published gem or new repo.
- Unified report: 49 source hashes, six catalog rows, 93 assertions, no
  failures. Tampering with a model SHA256 in the report failed validation.
  The first integrated run hit the local execution limit; no report was
  published. The repeated run passed and published atomically.

## Run locally

With the verified Quint, Apalache and minimal Lean toolchains prepared:

    lean=$(bash script/lean-toolchain path)
    ruby script/run-verification-report "$lean" /tmp/verification.json
    SCIMABLE_VERIFICATION_REPORT=/tmp/verification.json ruby test/model_based/verification_report_test.rb

The report executes the MBT suite and fresh bounded and reference proof
checks, validates their evidence, and exercises the standalone installed
Quintable gem. It never derives pass status from descriptive catalog labels.
The named state properties are distinct from the full descriptive invariant
rows. Source hashes reflect the actual local files, not an asserted Git tree.
The result is evaluated_gates_passed with coverage_complete=false. Veil model
proofs, Ruby implementation proofs and production host persistence/concurrency
remain not evaluated. No runtime code was changed.

## Veil bootstrap remains pending

Dedicated workflow veil-bootstrap.yml (run 48468942351) bootstraps the pinned
Quint workspace using the upstream semaphore proof fixture at immutable commit
8f5ca049111972f3cb64e7b4e5c18e71275b4dd3, with both file blob hashes checked.
Quint's pinned Lean 4.35.0 and Veil commit 57447722e7f25f06c75cff8735d10d41697afc14
are used. The workflow exports a manifest and numbered <=190 MiB archive parts
only after the upstream proof succeeds. The workflow is an acquisition step,
not evidence that the Scimable candidate proof checks. Its completion, archive
transfer, relocation, offline upstream smoke and actual Scimable model proof
are still pending. A successful connected build alone is insufficient. Do not
claim Veil integration is ready until the local positive and negative controls
pass using the transferred workspace and the exact model/proof hashes.
