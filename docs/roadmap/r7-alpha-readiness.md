# R7 alpha readiness checkpoint

Status: R7 A-C engineering checkpoint complete, release approval blocked. Exact tested main `92e84ef36bb4149e2a31977fa6e0a4e428753419` (PR #39, all 21 checks and 10 workflows passed; all eight post-merge workflows succeeded). Evidence is for the named revisions only. The documentation closeout is not a new verified package or a release authorization.

| Alpha criterion | Evidence | Remaining |
|---|---|---|
| A1 lifecycle | B.1/B.2 both Rails modes, explicit nullable/default-free opt-in, guard and exact-true witness | Live host grant reconciliation; default boolean contract intentionally rejects removal |
| A2 filters/PATCH/discovery | Final Patch C 7/8 raw and 8/8 adapted Go filter requirements, 12 adapted HTTP requests; 218/218 synthetic optional-active Python profile | Raw TestResource schema setup, full upstream suite, broader root filters, custom resource extensions; no broad advertisement |
| A3 credentials | Patch A/B durable scoped reference, fresh installed CLI create/list/rotate/revoke and concurrent/rollback tests on SQLite/PG | Host operator policy, key custody, live revocation, independent security review |
| A4 onboarding | Fresh Rails installed gem, sandbox guide and CLI | New live managed-credential Okta run, second directory, Entra |
| A5 runtime | Patch A compatibility probes Ruby 3.3.14/3.4.13/4.0.10, older versions temporarily override gemspec | Official >=4.0 stays until approval; rerun latest candidate matrix before expanding |
| A6 release | Current main non-publishing rehearsal and locked advisory scans passed; negative tests passed | Toolchain triage, private disclosure, support policy, publisher protection and approval |

Existing G01-G06 and R5 gates remain independent of CI. Do not publish based on this checkpoint. A non-production experimental alpha policy was proposed in [R7 roadmap](r7-review-driven-improvements.md), not approved. The maintainer must decide whether independent review is a prerequisite for any public alpha or beta/production only; no unresolved critical/high finding may be waived by a label. Live production credentials/deployment not touched.

Owner-side checklist: approve supported runtime and experimental scope; confirm private vulnerability report channel/support limits; review security and live-provider blockers; verify RubyGems ownership and trusted publisher, protected refs/environment and reviewer; review exact rehearsal artifact and approve release separately. See [trusted publishing runbook](../security/trusted-publishing.md). No release tag, publisher activation or registry push in R7 C.

## Exact final engineering evidence (2026-12-16)

- PRs [#37](https://github.com/sergii/scimable/pull/37), [#38](https://github.com/sergii/scimable/pull/38), [#39](https://github.com/sergii/scimable/pull/39) merged. Patch C head `660c819c2cd99f4b7c230092ef88ee4c87a14826`, merged tree `9b92aba9826ea6d6ddf8b120fecdf051c2f9502c`. [Preflight 5/5](https://github.com/sergii/scimable/actions/runs/49686998044) and [Go diagnostic jobs 2/2](https://github.com/sergii/scimable/actions/runs/49686997980). Core 287 runs, 27,945 assertions, no failures/errors/skips; credential lab SQLite and PostgreSQL each 9/79. Raw filter 7/8, adapted 8/8; both full upstream exits 1. No full conformance claim.
- [Main CI](https://github.com/sergii/scimable/actions/runs/49689757417), [Quint](https://github.com/sergii/scimable/actions/runs/49689757456), [comparison](https://github.com/sergii/scimable/actions/runs/49689757385), [extended](https://github.com/sergii/scimable/actions/runs/49689757406), [parity](https://github.com/sergii/scimable/actions/runs/49689757309), [mode comparison](https://github.com/sergii/scimable/actions/runs/49689757318), [audit](https://github.com/sergii/scimable/actions/runs/49689757489), [rehearsal](https://github.com/sergii/scimable/actions/runs/49689757509) succeeded. Offline dependency export skipped on main by workflow condition; its PR check passed.
- Rehearsal exact gem `scimable-0.0.1.alpha1.gem`, 85 files, MIT, SHA256 `3fed7dde19298b0c98bab3d22c49bbe429832b093999ab775daa8db29d92da9a`. Package checksums before/after verified; fresh installed Rails auth, discovery, two scopes, CRUD, rollback, membership cleanup, credential create/revoke/list/rotate and reload passed. Artifact 16950760451, archive digest sha256:2be3bea8d31e5b8f45fbbdf1723ebafb589428328291586ecc73d4086dfd3455, expires 2027-01-15. Not a protected tag build or signed provenance.
- Audit 49689757489: locked core and Rails bundles passed; RubySec database `d11a2222ee4190dd621fae93ebf79dbf1cacd049` (2026-12-13). Artifact 16948064586, archive digest sha256:16c7b12723bdfe9ac4199edb151d7136717e30c4f3600c9ab9052f2990e94b49, expires 2026-12-30. Artifact metadata and runner logs inspected; archives not independently downloaded. Not a full toolchain or independent security audit.

## Remaining decisions and next engineering work

| Owner | Required action |
|---|---|
| Maintainer | Explicitly approve or reject experimental sandbox-only public alpha policy and existing Ruby >=4.0 / Rails 8.1 support boundary; determine whether independent audit is required for public alpha or beta/production. Do not infer approval from engineering completion. |
| Maintainer | Verify private reporting, support limits, registry ownership/owner ID, trusted publisher, protected tag and environment reviewer settings. No credentials in chat or logs. |
| Engineering | Review current toolchain/advisories and remaining security gaps; make credential DB and raw/adapted diagnostic repeatable in permanent CI with explicit expected-result policy. Preserve live provider gates. |
| Engineering + maintainer | After applicable gates reviewed, implement/review protected publishing workflow, rehearse exact reviewed tag without publication, obtain explicit approval for registry push. |
| Next engineering track | R7.4a behavior-preserving internal seams before universal mapping (R7.4b); R7.3 OAuth/WIF, operational guardrails and provider acceptance remain separate. |

Publication remains blocked. No tag, GitHub release, registry push, production deployment, Ruby support expansion or gate downgrade is authorized by this closeout.
