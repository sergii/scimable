# R6 E1-E5 closeout

Baseline: Scimable e786bde4401aa4c9f5619ffbc4f920f2beb82339, CRMable e5282c850384eda7112ef53d989322ffa71411d8. Both baseline main CI green (49438542920 and 49421278285). Patches A-D merged in Scimable PRs 32-35; CRMable R6.3/4 in PRs 31-33. No deployment or publication authorized.

| Increment | Candidate scope | Gate |
|---|---|---|
| E1 | README, changelog, roadmap, machine-readable coverage and release evidence synchronization | Parse structured ledgers; preserve historical evidence and conservative flags |
| E2 | CRMable exact Scimable candidate Git pin | Full PostgreSQL migrations/schema/rollback, Rails/Node/isolated startup; source-aware grants and journal regression |
| E3 | Explicit immutable mapped scalar User profile attributes, both modes | SQLite/PostgreSQL source/installed gem acceptance: discovery, first assignment, identical value, PUT omission, explicit clear rejection, PATCH atomicity, mapping-hook protection, scope |
| E4 | CRMable reference application benchmark | Bounded seeded PostgreSQL measurements of HTTP mutation, reconciliation and existing-session authorization; no production SLA claim |
| E5 | First-party release/security boundary review, fresh locked dependency scans, package rehearsal | Record scope and blockers; no independent certification or publication |

E3 deliberately supports only top-level scalar profile fields. No configurable identity/active/membership protection overrides, no arbitrary complex/custom immutable fields, writeOnly/returned/uniqueness semantics, or database-level immutability. All writers must obey the same policy. R6.11 remains bounded.

## Evidence and release constraints

Prior R6 and R5 records remain valid for their original candidates; new evidence must identify exact commits and environments. Existing generic filter independent coverage is absent; active removal deviation remains; discovery flags unchanged. Neither an expected-results green CI nor zero known dependency advisories implies universal SCIM conformance or safety.

E5 owner-side blockers: independent security review, live cross-directory bearer and revocation, live Entra registration, verified private disclosure, protected tags/environment, publisher ownership/OIDC, support policy approval, toolchain/experimental dependency triage, explicit publication approval. No credentials, deployment, release/tag or permission changes in this batch. CRMable production scheduler, backoff/dead-letter/retention, real host acceptance and measured operational latency remain outside the synthetic benchmark. TLC PR #9 remains experimental and outside closeout.

Do not merge a CRMable pin to an unmerged Scimable candidate; verify Scimable merge ancestry and CI first. Candidate preflight must run on exact SHAs, then normal PR CI. Retain actual failure counts and bounded limitations.

## Final engineering checkpoint (2026-12-15)

Scimable PR #36 merged as `29353e07718a34ac7ff0ebc68ab1d9a719a5fc88`; CRMable PR #34 merged as `9847cec013054fc81f6aa60c4c3a4a2f2d905aff`. Both exact preflights and all applicable post-merge checks passed; CRMable lockfile pins the tested Scimable parent. E1/E2 engineering complete; E3 bounded, E4 reference evidence only, E5 partial. See [exact release-candidate evidence and outstanding owner gates](../security/rc-alpha1-evidence.md). No publication or deployment authorized.
