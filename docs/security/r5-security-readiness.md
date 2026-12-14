# R5.5 - Security readiness checkpoint

Date: 2026-12-14. Reviewed Scimable main e431a519616cad28232f195ad4dbd260cd14393a; CRMable lab commit 86d9dd737d5c7bce06f031074d2d0d5620d87c9b. First-party targeted review and release evidence, not an independent audit or production certification.

## Verified evidence and residual risks

| Boundary | Evidence | Status |
|---|---|---|
| Package and API | PR #26 all 15 checks, post-merge CI 49364057780; fresh installed gem and explicit policies | Bounded PASS |
| Tenant isolation and rollback | SQLite/PostgreSQL comparison and Batch 5 acceptance; R2 audit; scoped models and composite foreign keys | Bounded PASS, all external writers must obey locking rules |
| Credential handling | CRMable ScimAcceptance#principal checks 32-512 byte token, SHA256 digest, constant-time comparisons, exactly one matching directory, trusted profile | Source reviewed; no token issuance or session revocation |
| Live Okta security | CRMable run 49174159275 missing/invalid bearer, group rollback and cleanup | Partial; second bearer unavailable and revocation not run |
| Local credential boundaries | CRMable integration tests cover both directories and invalid/revoked/ambiguous credentials | Reference only, not live rotation |
| Diagnostic minimization | CRMable provider-lab.ru captures rejected bodies only when explicit diagnostics flag is 1 | Flag saved as 0, deploy dep-dcg48ueq1p3s73ennbq0 observed live; verify live deployment before claiming active shutdown |
| Host exposure | provider-lab.ru restricts paths/hosts, uses fixed metadata logs, query/body limits and process-local rate limiter | Reference lab, not distributed rate limit or production edge certification |
| Independent review | R2 first-party audit, no independent sign-off | OPEN |

Existing R2 findings and limits remain in r2-audit.md. New dedicated configuration calls the existing explicit mapping/storage path; does not create credentials, routes or policies. No new runtime behavior proposed in this security increment. Do not conclude absence of vulnerabilities from green CI.

## Dependency evidence

PR #26 [audit](https://github.com/sergii/scimable/actions/runs/49241402739) reported core: passed and rails: passed, bundler-audit 0.9.3, fresh RubySec database d11a2222ee4190dd621fae93ebf79dbf1cacd049, 2026-12-14T08:09:13Z. Artifact [16729607805](https://github.com/sergii/scimable/actions/runs/49241402739/artifacts/16729607805). Current candidate requires a new scan. Existing audit has no ignore exemptions. This increment requires JSON results to be an array and empty on success, records finding counts and runs on main as well as PR/manual. It does not scan OS/runtime/action code or the separately resolved experimental comparison bundle. No dependency upgrades included.

Toolchain source check on 2026-12-14: Ruby 4.0.10 is the latest listed stable 4.0 patch and includes November security fixes (https://www.ruby-lang.org/en/downloads/releases/). Bundler 4.0.20 is behind 4.0.25 (2026-11-25) and 4.1.2 (2026-12-09); https://blog.rubygems.org/. Evaluate update separately with exact lockfile/checksum and offline export acceptance; do not label age itself a confirmed vulnerability. Experimental competitor locks and tooling/OS/actions require separate review. No blanket toolchain safety claim.

## Owner-side verification

Repository is public. GitHub connector denied main branch protection read (403), does not expose private vulnerability reporting or environments endpoints, and returned an empty repository rulesets list. These are not proof that all protections are absent or present. No admin settings were changed.

Before publication, maintainer must:
1. Enable and verify Private vulnerability reporting in repository Settings > Advanced Security and confirm a private reporting contact and notification routing. Official instructions: https://docs.github.com/en/code-security/how-tos/report-and-fix-vulnerabilities/configure-vulnerability-reporting/configure-for-a-repository
2. Verify protected main and release-tag rules, protected rubygems-production environment and required reviewers, and RubyGems ownership / pending trusted publisher (see trusted-publishing.md). Confirm in owner UI; no API tokens in chat.
3. Approve alpha support/compatibility limitations, review independent security and unresolved live provider gates. Remove temporary elevated Okta lab admin role if no longer necessary. No live credential rotation or role changes performed here.
4. Approve publication separately. Do not add OIDC permissions or an active release workflow until protections and owner identity are verified.

## Exit criteria

Engineering checkpoint may merge with green CI and audit evidence, while R5.5 remains partial until unresolved security requirements are explicitly addressed. No GA gate promotion. No release tag, version bump, publication, or change to live bearer credentials. Render configuration update merged only CRMABLE_SCIM_DIAGNOSTICS=0 and triggered one deploy of the existing lab commit.
