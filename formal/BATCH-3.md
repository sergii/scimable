# Batch 3: authentication, active lifecycle, PATCH and invariant catalog

Local evidence, 2026-12-10. Imported exact runtime blobs from cb798fb;
targeted partial checkout, Linux x86_64, Ruby 3.3.8, Minitest 5.20.0,
Quint 0.35.0 with verified release digest and TypeScript backend.

| Model | Seed | Traces | States | Simulated properties |
| --- | ---: | ---: | ---: | --- |
| Authentication | 46 | 32 | 992 | failClosed, validPrincipal |
| Active lifecycle | 47 | 32 | 992 | assignedBoolean, optionalDomain |
| PATCH atomicity | 48 | 32 | 992 | validMembers, userValuesPaired |

Each model also checked 64 simulations with 30 steps per run; all modeled
actions appeared in the 32 exported traces per model. Combined replay:
6 tests, 201 assertions, zero failures/errors/skips. Catalog: 1 test, 184
assertions, zero failures/errors/skips. The direct helper snapshots and
observed outcomes are checked after every replayed action.

Three isolated local source mutants were rejected (exit 1): bypass malformed
credential checking (unexpected verifier call), set active=true on PUT omission
(expected false), and apply User PATCH directly to its input snapshot (mutation
detected on a late noTarget failure). No mutant was committed.

PATCH coverage includes early invalid path, late unmatched filtered email,
valid multi-operation User update, valid/invalid Group batches and clearing.
The original snapshots are checked, including nested values. Host database
rollback, concurrent writes and uniqueness enforcement are not proven.
Authentication delegates actual credential validity to a trusted host. Active
policy does not imply login authorization. Catalog evidence is a bounded
simulation/replay record, not a proof. Source links and statuses are descriptive;
model and witness file existence and schema are checked by the catalog test.

The new sub-pipeline ran locally end-to-end. The full six-model pipeline and
Ruby 4.0.10/Rails acceptance are independent remote gates. No runtime files
or runtime dependencies changed. Next batch: bounded verification, broader
host isolation witness, proof experiment and evidence reporting.
