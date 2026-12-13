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
| R5.1 package | Install exact built gem, digest, files, no mandatory Rack/Rails dependencies | Existing package smoke; candidate rerun required |
| R5.2 DX | Fresh Rails app, normal CLI generators, idempotent install, migrate, explicit scope/credential configuration, doctor and mounted CRUD | New workflow pending |
| R5.3 docs | Accurate README, working Rails guide, clear safe defaults and API boundary | Reviewed edits; executable evidence pending |
| R5.4 release contract | Explicit alpha compatibility and support policy | Proposed below; maintainer review needed |
| R5.5 security | Fresh advisory results, toolchain review, private report channel, production credential/transaction review | Open |
| R5.6 publication | Verify owner, protected tag/environment, OIDC and explicit publication approval | Open |

R5.2 uses an installed package and a genuinely fresh generated Rails application, with disposable SQLite and synthetic tokens; no repository source on the runtime load path, no live customer data, no app linking. Existing PostgreSQL acceptance and independent protocol checks remain separate. The job records the candidate package SHA256 and runs the generated app's install, migration, doctor and scoped HTTP smoke. No public demo service is started.

## Proposed alpha API and support policy

- Keep the package name scimable, Ruby >=4.0, Rack-first core and optional Rails engine. Preserve the existing Scimable::Rails alias and documented explicit adapter contracts. Rails 8.1 is the tested line; no promise for older Ruby/Rails.
- Pre-1.0 experimental API may evolve with changelog/migration notes. Do not silently change security defaults or treat profile labels as real-provider certification. Explicit strict_rfc profile is recommended for new integrations; existing legacy default stays for compatibility.
- Host owns authentication, policies, directory bindings, persistence, transactions, session revocation, delivery, TLS and operations. Generated files must not grant access or create a working route automatically.
- Default and opt-in capabilities are distinct. Bounded scale features require configuration; Bulk is experimental. No universal SCIM compliance, nested-group or password-sync claim.
- No security support window or SLA is established until maintainer approval and a verified private contact. Do not imply a published or supported release yet.

## Remaining non-DX gates

Entra live registration unavailable; Okta second-scope bearer not available and revocation not run. Independent security review and production credential/transaction acceptance remain separate. G01-G06 are not automatically closed by CI. See [release gates](release-gates.yml) and [publishing runbook](../security/trusted-publishing.md). No publication should occur until explicit approval and applicable release gates have been reviewed.
