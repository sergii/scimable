# Alpha 1 release-candidate evidence - 2026-12-15

Status: engineering rehearsal passed; release authorization BLOCKED. This is a first-party evidence checkpoint, not an external security audit, approval to publish, or verification of production controls.

## Exact artifact

- Scimable main: `29353e07718a34ac7ff0ebc68ab1d9a719a5fc88` (PR #36; tested head `ddb71485d7c5f65db7f67a95e162c402b2c9aab9`).
- CRMable main: `9847cec013054fc81f6aa60c4c3a4a2f2d905aff` (PR #34); lockfile pins the tested Scimable head, which is a parent of the merge commit.
- Version: `0.0.1.alpha1`; 79 files; Ruby 4.0.10; Bundler 4.0.20.
- Build: 2026-12-15T11:20:44Z; [rehearsal 49528187056](https://github.com/sergii/scimable/actions/runs/49528187056).
- [Artifact 16872296578](https://github.com/sergii/scimable/actions/runs/49528187056/artifacts/16872296578), expires 2027-01-14T11:21:23Z. Archive digest: `sha256:4cc97ed6193bcf8a3b184bae91901df4c63005d8c6bed66a6c4f6103780a3075`.
- Gem SHA256: `55bd9b410c4f228cf883bbbb5ed9ab6711653b2325f8185dfe2174fbf5daa3c9`. Digest verified by the rehearsal before/after isolated core and fresh Rails tests; logs inspected, artifact not independently downloaded here. Archive digest is distinct from gem digest.

## Engineering evidence

| Gate | Observation |
|---|---|
| Scimable exact preflight | [49516595418](https://github.com/sergii/scimable/actions/runs/49516595418), 4/4 jobs |
| CRMable exact preflight | [49516655205](https://github.com/sergii/crmable/actions/runs/49516655205), 4/4 jobs |
| Scimable PR #36 | 10 workflows, 21/21 checks |
| CRMable PR #34 | 3/3 checks |
| Scimable post-merge | [49528186918](https://github.com/sergii/scimable/actions/runs/49528186918) and seven other successful workflows; 18 applicable checks passed, PR-only offline export skipped by design |
| CRMable post-merge | [49531737621](https://github.com/sergii/crmable/actions/runs/49531737621), 3/3 checks, 25 Rails tests/352 assertions, 1 benchmark execution/339 assertions, 19 Node tests |
| Core tests | 280 runs/27,855 assertions, zero failures/errors/skips |
| Installed package | Exact archive, fresh Rails lifecycle and reload passed |
| Locked dependency advisory audit | [49528187242](https://github.com/sergii/scimable/actions/runs/49528187242), both bundles zero findings, no exemptions; RubySec revision `d11a2222ee4190dd621fae93ebf79dbf1cacd049`; [artifact 16871063890](https://github.com/sergii/scimable/actions/runs/49528187242/artifacts/16871063890), expires 2026-12-29T11:20:46Z |

Locked audit does not cover the entire toolchain, OS, CI actions, experimental dependencies or first-party code. Re-run on the actual protected release tag; do not reuse expired evidence.

### Protocol evidence is not universal conformance

Current main independent external job 152485968091: raw 142 passed/7 failed/8 skipped; adapted normal 163 passed/0 failed/8 skipped; default generic probe 217 passed/1 failed; optional active probe 218 passed. Generic diagnostic job 152485968235: raw 192 passed/11 failed, adapted 217 passed/1 failed; active-removal deviation remains. These are expected-results gates, not all-green independent RFC tests. Independent generic filter coverage remains absent. No discovery flag promotion.

## Owner-side release decisions

| Gate | Status / required action |
|---|---|
| GitHub protection | UNVERIFIED: branch-protection read denied (403); rulesets list returned empty. Neither proves effective tag protection. Owner must verify actual protections and permitted bypasses. |
| Private vulnerability reporting | UNVERIFIED: connector did not support settings endpoint. Enable and verify private reporting in GitHub settings; establish maintainer contact and response policy. |
| RubyGems name/account | UNVERIFIED: no GitHub releases returned; public registry lookup did not establish name availability or pending publisher ownership. Check authenticated RubyGems account and numeric owner ID. |
| Publishing environment | UNVERIFIED: connector did not support environments endpoint. Configure approved reviewer/ref policy, protected tag and matching trusted publisher per [runbook](trusted-publishing.md). |
| Independent review | OPEN: review threat model, scoped writes, credential lifecycle, immutable mapping, host transaction/outbox and revocation. Independent reviewer must record findings and dispositions. |
| Live provider acceptance | OPEN: second-directory Okta, revoked bearer, Entra live registration and production host evidence. |
| Operations and support | OPEN: production scheduler/retry/retention, policy coverage, real latency, support policy and toolchain triage. |
| Publication | NOT AUTHORIZED. No active release workflow, tag, deploy or gem push created here. |

Decision: keep the candidate unpublished. Owner configuration and independent/live evidence cannot be inferred from CI. Any new source commit requires fresh exact-tag package and test evidence before publishing; this document records the original candidate and does not certify its own commit.
