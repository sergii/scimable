# 0029: Local alpha release validation

Status: draft, not published; release authorization is pending. The version
remains `0.0.1.alpha1` under MIT. This is a local candidate, not an assertion of
production readiness or complete SCIM conformance.

## Fail-fast release gates

The baseline GitHub CI ran the core suite, package smoke, Rails boot probe and
standalone Users HTTP suite. The local workflow update closes that coverage gap:

1. Static checks: Ruby files in lib, test, experiments and examples; shell syntax
   for release scripts; existing Git whitespace check.
2. Core: `MT_CPU=2 bundle exec rake test` with the core bundle.
3. Package: `bash script/verify-package` builds and installs privately, checks
   actual archive metadata and installed files, MIT, zero declared runtime
   dependencies, and optional endpoint loading outside the source tree.
4. Protocol: `bash script/test-rails source` executes the separate test processes
   for SCIM fixtures, mounted endpoints and CRMable experiments. The subsequent
   `bash script/test-rails installed` builds a fresh package, installs it in a
   private gem directory and repeats the four mount suites in a temporary host
   directory. Every test process checks the resolved Scimable installation path.
5. The existing same-repository PR-only offline dependency export remains last.
   Export is not a substitute for the preceding gates.

Set `BUNDLE_GEMFILE=experiments/scimitar/Gemfile` and install that bundle before
running the Rails scripts. The installed run reuses Rails bundle gem paths but
is deliberately outside Bundler; it is not a claim that every transitive
activation is identical to the Rails lockfile in arbitrary shared gem homes.

## Local evidence

Ruby 4.0.10, Rails 8.1.4.1, Minitest 6.1.0, SQLite3 2.10.2. Core and source
regression use the previously exported offline lockfiles. Results:

| Gate | Tests | Assertions | Result |
| --- | ---: | ---: | --- |
| Core | 67 | 497 | Pass |
| Source protocol, mounted endpoints and host experiments | 189 | 3741 | Pass |
| Total distinct regression | 256 | 4238 | Pass |
| Installed mount acceptance (repeat) | 42 | 905 | Pass |

Zero failures, errors or skips. Local core wall time 0.41 s, source Rails gate
11.03 s, installed gate 3.12 s (including package build/install for the latter).
Package smoke and syntax checks passed. Two builds with the same
SOURCE_DATE_EPOCH=1796860800 produced identical bytes in this environment;
this is not cross-platform reproducibility evidence. No change to runtime
source, public endpoints, dependency declarations or version in this revision.

## Release checklist

- [x] MIT license and package metadata present.
- [x] Local full regression and isolated package smoke.
- [x] Local installed-gem acceptance with synthetic host adapters.
- [x] Local fail-fast workflow draft covers all currently selected suites.
- [ ] Run the updated workflow on GitHub Actions after explicit authorization.
- [ ] Confirm name ownership/availability, copyright attribution and private
  vulnerability reporting before publication.
- [ ] Review the cumulative patch against the actual repository, resolve
  outstanding review findings, and approve the intended public API.
- [ ] Decide whether to publish a bounded experimental alpha before actual
  provider acceptance; do not claim verified Entra/Okta/Doorkeeper support.
- [ ] Verify real Doorkeeper with a compatible dependency bundle.
- [ ] Run real Entra and Okta provisioning against an explicitly authorized
  test deployment, including authentication, retries and lifecycle changes.
- [ ] Verify production host transactions, scope visibility and concurrency;
  review capacity, rate limiting, logging and error reporting.
- [ ] Authorize publication, release tag and release notes separately.

The last three technical gates are required before claiming production-ready
provider integration. A limited alpha may be published only after an explicit
maintainer decision about its scope and remaining limitations. No GitHub
workflow was run or updated remotely, no real provider calls were made, and no
commit, tag, push or RubyGems publication has been performed.
