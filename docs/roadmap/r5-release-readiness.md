# R5 - Alpha release readiness

Candidate: 0.0.1.alpha1, unpublished. Goal: a clear, installable Ruby/Rack-first alpha with an opt-in Rails 8.1 integration. No GA or production certification claim, release tag, push, owner changes or publishing authorization in this batch.

## Verified prior evidence

| Stage | Evidence | Scope |
|---|---|---|
| R1 | Five implementation batches merged (#7, #8, #10, #11, #13) | Bounded reference and isolated-package tests |
| R2 | [First-party security review](../security/r2-audit.md) | Not an external audit |
| R3 users | [Readback](https://github.com/sergii/crmable/actions/runs/49115895254), [profile update](https://github.com/sergii/crmable/actions/runs/49118251462), [assignment lifecycle](https://github.com/sergii/crmable/actions/runs/49119331121) | Real Okta lab, stable ID and active state; no app session revocation |
| R3 groups | [Group lifecycle](https://github.com/sergii/crmable/actions/runs/49172562667) | Create, membership, rename, repeated sync and cleanup with independent readback |
| R3 security | [Security closeout](https://github.com/sergii/crmable/actions/runs/49174159275) | Missing/invalid bearer, rollback, synthetic cleanup and baseline passed; cross-directory blocked, revocation not run |
| R4 | [Post-merge comparison](https://github.com/sergii/scimable/actions/runs/49176530729) | 14/14 Scimable, 13/14 native Scimitar |
| R4.2 | [Extended comparison](https://github.com/sergii/scimable/actions/runs/49178320371), [regression CI](https://github.com/sergii/scimable/actions/runs/49178320338), [PR #24](https://github.com/sergii/scimable/pull/24) | 224 executions, 28 per configured profile per DB |

R4.2 recorded Scimable 28/28 on both SQLite and PostgreSQL; Scimitar 20/28 and 19/28; batch lookup 21/28 and 20/28; Scimaenaga 16/28 on both. The alternate Scimitar mapping resolves repeated membership insertion; PostgreSQL compound boolean filter failed in both Scimitar profiles. These are positive contract observations, not general rankings or all RFC requirements. Resolved competitor lock retained in the run artifacts. The extended dependency resolution is not yet a committed immutable competitor lock.

## R5 acceptance gates

| Gate | Required evidence | Status |
|---|---|---|
| R5.1 package | Install exact built gem, digest, files, no mandatory Rack/Rails dependencies | PASS at PR #25 (36ba619) |
| R5.2 DX | Fresh Rails app, normal CLI generators, idempotent install, migrate, explicit scope/credential configuration, doctor and mounted CRUD | PASS at PR #25 (API-only Rails / SQLite) |
| R5.3 docs | Accurate README, working Rails guide, clear safe defaults and API boundary | PASS at PR #26 (dedicated helper) |
| R5.4 release contract | Explicit alpha compatibility and support policy | Technical review PASS at PR #26; support policy approval open |
| R5.5 security | Fresh advisory results, toolchain review, private report channel, production credential/transaction review | Engineering checkpoint merged; partial |
| R5.6 publication | Verify owner, protected tag/environment, OIDC and explicit publication approval | Non-publishing rehearsal PASS at PR #28 and main; publication blocked |

R5.2 uses an installed package and a genuinely fresh generated Rails application, with disposable SQLite and synthetic tokens; no repository source on the runtime load path, no live customer data, no app linking. Existing PostgreSQL acceptance and independent protocol checks remain separate. The job records the candidate package SHA256 and runs the generated app's install, migration, doctor and scoped HTTP smoke. No public demo service is started.

## Proposed alpha API and support policy

- Keep the package name scimable, Ruby >=4.0, Rack-first core and optional Rails engine. Preserve the existing Scimable::Rails alias and documented explicit adapter contracts. Rails 8.1 is the tested line; no promise for older Ruby/Rails.
- Pre-1.0 experimental API may evolve with changelog/migration notes. Do not silently change security defaults or treat profile labels as real-provider certification. Explicit strict_rfc profile is recommended for new integrations; existing legacy default stays for compatibility.
- Host owns authentication, policies, directory bindings, persistence, transactions, session revocation, delivery, TLS and operations. Generated files must not grant access or create a working route automatically.
- Default and opt-in capabilities are distinct. Bounded scale features require configuration; Bulk is experimental. No universal SCIM compliance, nested-group or password-sync claim.
- No security support window or SLA is established until maintainer approval and a verified private contact. Do not imply a published or supported release yet.

## Remaining non-DX gates

Entra live registration unavailable; Okta second-scope bearer not available and revocation not run. Independent security review and production credential/transaction acceptance remain separate. G01-G06 are not automatically closed by CI. See [release gates](release-gates.yml) and [publishing runbook](../security/trusted-publishing.md). No publication should occur until explicit approval and applicable release gates have been reviewed.

## R5.4 API review

R5.1-3 evidence: [Fresh Rails](https://github.com/sergii/scimable/actions/runs/49237658555), [full CI](https://github.com/sergii/scimable/actions/runs/49237658552), [audit](https://github.com/sergii/scimable/actions/runs/49237658646), PR #25 merged as 93f87e8523b1c17cc7318010be93b977d4654d1d; [post-merge CI](https://github.com/sergii/scimable/actions/runs/49238376482) and [Quint](https://github.com/sergii/scimable/actions/runs/49238376431) succeeded. Fresh acceptance used API-only Rails and SQLite, not a full-stack Rails application or independent production review.

See [public API review](../rfc/0039-public-api-review.md). New dedicated helper is additive; existing explicit mapping and Rack API remain. Candidate acceptance pending for the helper. No release version or support window approved.

## R5.4 and R5.5 follow-up

PR #26 merged at e431a519616cad28232f195ad4dbd260cd14393a with all 15 checks passed. Main CI 49364057780, comparison 49364057806, extended comparison 49364058188 and Quint 49364057809 passed. The additive dedicated helper passed the fresh installed-gem host. Technical public API review is complete for this alpha increment; maintainer support-policy approval remains open. R5.5 evidence, constraints and owner-side steps are in [security readiness](../security/r5-security-readiness.md). No release authorization.

## R5.6 release rehearsal

PR #27 merged at 97f231f7c515654965e00027b322b5930c8db999 with all 10 checks passing. Advisory run 49374346099 recorded zero findings in each of the two locked bundles, artifact 16801726032. Diagnostic shutdown deployment is live. Remaining security/owner requirements are unchanged. The rehearsal workflow builds one unpublished alpha archive and verifies that exact file in isolated core and fresh API-only Rails acceptance; SHA256, source commit, lock digests, package file list and verification logs are retained in a run artifact. No release tag, OIDC, GitHub release or RubyGems push. A rehearsal artifact is not release approval, a protected tag build, or signed provenance. See [runbook](../security/trusted-publishing.md).

PR #28 merged as 7163625ea79e38921f6b3a7dabe9c876c9ce80ef. Main CI 49376897250, Quint 49376897477, dependency audit 49376897666 and rehearsal 49376897311 succeeded. Main candidate artifact 16802312277; SHA256 ff712338e7f90a13baf2a019625014a77e4779fde8a29bbbff9158148f7346e5; isolated package and Fresh Rails PASS. No protected release tag or publishing authorization. Subsequent development planned in [R6 roadmap](r6-integration-and-parity.md); R5 open gates remain independent.

## Post-R6 release checkpoint (2026-12-15)

See [Alpha 1 release-candidate evidence](../security/rc-alpha1-evidence.md) for exact package digest, current main acceptance, dependency advisory results, independent protocol deviations and owner-side blockers. Non-publishing rehearsal passed. R5.5 remains partial and R5.6 publication remains blocked; no release approval implied.
