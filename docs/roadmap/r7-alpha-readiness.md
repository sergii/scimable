# R7 alpha readiness checkpoint

Status: proposed release review, not approval. Candidate C.3 includes diagnostics and documentation; its preflight is pending. Merged baseline d96525a81048e60ecf4db11612e80e4649a20372 (Patch B, 8/8 post-merge workflows green). Evidence is for the named revisions only.

| Alpha criterion | Evidence | Remaining |
|---|---|---|
| A1 lifecycle | B.1/B.2 both Rails modes, explicit nullable/default-free opt-in, guard and exact-true witness | Live host grant reconciliation; default boolean contract intentionally rejects removal |
| A2 filters/PATCH/discovery | C.2 7/8 raw and 8/8 adapted Go filter requirements, 12 adapted HTTP requests; 218/218 synthetic optional-active Python profile | Raw TestResource schema setup, full upstream suite, broader root filters, custom resource extensions; no broad advertisement |
| A3 credentials | Patch A/B durable scoped reference, fresh installed CLI create/list/rotate/revoke and concurrent/rollback tests on SQLite/PG | Host operator policy, key custody, live revocation, independent security review |
| A4 onboarding | Fresh Rails installed gem, sandbox guide and CLI | New live managed-credential Okta run, second directory, Entra |
| A5 runtime | Patch A compatibility probes Ruby 3.3.14/3.4.13/4.0.10, older versions temporarily override gemspec | Official >=4.0 stays until approval; rerun latest candidate matrix before expanding |
| A6 release | Prior non-publishing rehearsals, locked advisory scans, negative tests | Current exact release artifact and dependency/toolchain triage, private disclosure, support policy, publisher protection and approval |

Existing G01-G06 and R5 gates remain independent of CI. Do not publish based on this checkpoint. A non-production experimental alpha policy was proposed in [R7 roadmap](r7-review-driven-improvements.md), not approved. The maintainer must decide whether independent review is a prerequisite for any public alpha or beta/production only; no unresolved critical/high finding may be waived by a label. Live production credentials/deployment not touched.

Owner-side checklist: approve supported runtime and experimental scope; confirm private vulnerability report channel/support limits; review security and live-provider blockers; verify RubyGems ownership and trusted publisher, protected refs/environment and reviewer; review exact rehearsal artifact and approve release separately. See [trusted publishing runbook](../security/trusted-publishing.md). No release tag, publisher activation or registry push in R7 C.
