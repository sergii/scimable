# Release preparation and supply-chain gates

Status: unpublished alpha; reviewed December 10, 2026. This is an engineering checklist, not release approval or a security certification.

## Dependency and artifact evidence

The gem has one runtime dependency, json (~> 3.2). Ruby >= 4.0 is the gemspec requirement, not a guarantee that all Ruby 4.0 patches are secure. The verified toolchain is Ruby 4.0.10, Bundler 4.0.20, JSON 3.2.0 and Rack 3.2.9; Rails 8.1.4.1 and Scimitar are reference/test dependencies only.

CI run 48620414906 at head 545b1b4a1494a95094c82928ecae6a40ef7cb410 (tested merge 6e35e0445482e0c5712f57584d9552a8bf18e9ca) passed static checks, 186 unit tests / 26,763 assertions, isolated 41-file gem installation, Rails protocol and independent external acceptance. PostgreSQL run 48620414963 passed 15 tests / 79 assertions; Quint run 48620415086 passed. None of these runs establishes production isolation or real-provider certification.

Imported artifact 16440922973 passed 114 manifest hashes. Verify the manifest in its extracted directory, then run the independent trusted-lockfile verification from the reviewed checkout:

    ruby script/verify-offline-locks /path/to/extracted/artifact

The two lockfiles match reviewed Git blobs; 15 core and 95 Rails checksum entries verified (the shared Bundler archive is counted in both). Missing, tampered and unexpected gem archives and a mismatched cached lockfile were rejected in local negative tests. The verifier assumes a trusted checkout and a safely extracted artifact in a trusted directory; checksums do not prove publisher identity or exclude malicious dependencies. Do not execute imported binaries until the relevant trust checks pass.

## Advisory review

Preliminary source review: Ruby 4.0.10 includes November 2026 security fixes; Rack 3.2.9 includes November security fixes; JSON 3.2.0 is outside the affected range of GHSA-9hj4-r449-hfvc. Bundler 4.0.20 is behind 4.0.25 on the 4.0 branch, so evaluate a separately validated tooling update. No dependency version was changed in this increment.

References:
- https://www.ruby-lang.org/en/news/2026/11/18/ruby-4-0-10-released/
- https://github.com/rack/rack/blob/main/CHANGELOG.md
- https://github.com/advisories/GHSA-9hj4-r449-hfvc
- https://blog.rubygems.org/
- https://github.com/rubysec/bundler-audit

A complete fresh audit of both lockfiles is required before publication. It was not run in the ephemeral environment because outbound GitHub DNS was unavailable. On a trusted networked runner, install the reviewed audit tool in an isolated tooling environment, then run:

    bundle-audit update
    bundle-audit check --no-update --gemfile-lock Gemfile.lock
    bundle-audit check --no-update --gemfile-lock experiments/scimitar/Gemfile.lock

Retain the exact audit tool version, database revision, checkout SHA, timestamp and results. Fail the release gate on unavailable/stale evidence or untriaged findings. Review Ruby, RubyGems/Bundler, OS libraries, CI actions and separately installed experimental tools as well; a lockfile scan does not cover them all.

## Publication checklist

- [x] Prior HEAD isolated package and reference acceptance.
- [x] Offline artifact integrity against reviewed lockfiles.
- [ ] Current HEAD complete CI after this hardening increment.
- [ ] Fresh advisory scan and dependency/toolchain triage.
- [ ] Review public API compatibility, including the Rails alias and legacy profile default.
- [ ] Review production credential lifecycle and scoped persistence; retain unresolved limits.
- [ ] Confirm private vulnerability reporting channel and maintainership.
- [ ] Configure protected release tags/environment and RubyGems Trusted Publishing (OIDC); pin release workflow actions to reviewed immutable SHAs and limit token permissions.
- [ ] Build from the reviewed tag, record gem digest and provenance, verify isolated installation.
- [ ] Obtain explicit approval to publish alpha with clear limitations.

Existing CI uses mutable action tags; release action pinning and protected publishing configuration are not claimed completed. Private vulnerability reporting could not be verified with the available repository permissions/API. Do not substitute a public issue for private disclosure.

RubyGems Trusted Publishing reference: https://guides.rubygems.org/trusted-publishing/

## Public contract review (initial)

Core remains Ruby/Rack-first, with no mandatory Rails engine or ORM. Existing endpoint and adapter signatures are preserved; the optional unit_of_work contract requires the host's actual outermost transaction. The compatibility alias Scimable::Rails still points to Scimable::Rack. The profile default is legacy only for alpha compatibility; explicitly configure strict_rfc for new integrations. These are documented experimental APIs, not a frozen 1.0 interface. Production storage, dynamic route binding, actual credential expiry/revocation, complete provider profiles, and live Okta/Entra remain open.

## Automated audit runner

A separate Dependency advisory audit workflow now scans both lockfiles with bundler-audit 0.9.3 on a fresh RubySec checkout. It records the checkout and advisory DB revisions, UTC time, lockfile hashes and reports. No advisory ignore exemptions are applied. A failed or missing report fails the job. This covers locked gem advisories, not Ruby runtime, OS, CI dependencies or independent experiments. Current results must be verified separately before publication. The workflow has read-only permissions and no publishing credentials. See [Trusted Publishing runbook](trusted-publishing.md).

## Verified audit follow-up (December 10, 2026)

PR #7 head b0ec21e5b6d8220677a11cd8ef859a1cabc69c48 passed CI 48628482816, PostgreSQL acceptance 48628482855, Quint 48628482916 and dependency audit 48628482870. Audit artifact 16446965446 was retrieved and its JSON reports inspected: both contain an empty results array. Bundler Audit 0.9.3; database revision b1a41cd1d1464a317abc560eec50da5e5000af9e; scanned merge tree b4668bda197d681080f9674a909b73d742e93bae at 2026-12-10T19:28:27Z. Core lock SHA256 9a217c266bf0db3a4d7b0b05f5c1a0221a12ed776382699bf72eb278d088d7c8; Rails lock SHA256 1d382b57703c68d0b58df8e3bdb062c3bfcf360f4ea95e944ca5e7e1eaf494f7. No ignore exemptions. This closes only the historical locked-dependency scan check at that exact tree; repeat a fresh scan at release. Batch 1 foundation was merged as 35c27ac5976d915425f65238d247f3810ea94824, not published. All remaining production, independent security, disclosure and publishing gates remain open.

## Five-batch reconciliation (December 12, 2026)

Merged implementation baseline `b9cc3e6236f9c835b3f48b485a0e1e150d614a14`: main CI 48973559956 and Quint 48973559944 succeeded. Batch 5 acceptance job 150629737280 recorded 861 test executions / 40,078 assertions / zero failures, errors or skips across source and isolated package/reference suites. The pre-merge PR #13 advisory workflow 48971854098 succeeded; the detailed advisory artifact has not been re-inspected in R1. Current provider, security, public API, protected publishing and private disclosure gates remain open. Offline bundle export is PR-only and was intentionally skipped on the main push. The historical checklist above remains historical; no release approval implied.

## R5 reconciliation (December 14, 2026)

Live Okta lab lifecycle and bounded security evidence are recorded in the [R5 ledger](../roadmap/r5-release-readiness.md). Live cross-directory and revocation are still unavailable/not run; Entra access remains blocked. R4.2 comparative acceptance completed both DB matrices. These are not independent security sign-off or production readiness. The fresh generated-host workflow must pass and release candidate dependency/toolchain evidence must be reviewed before approval. No release credentials or publishing permissions are added.

## R5.5 evidence checkpoint

See [security readiness](r5-security-readiness.md) for current reviewed source boundaries, prior locked audit evidence, Render diagnostic shutdown, toolchain triage and owner-only blockers. The audit workflow now also runs on main and explicitly requires a machine-readable zero-finding report. Independent audit, private reporting, real credential lifecycle and publishing protections are not closed. No publication workflow enabled.
