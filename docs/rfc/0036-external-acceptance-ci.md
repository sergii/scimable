# RFC 0036 - External acceptance CI

Status: implemented locally, remote execution pending.

## Decision

Keep the alpha runtime and packaged API unchanged. Add a required reusable
external acceptance workflow after internal protocol and installed-gem gates;
offline dependency export depends on its success. All external witnesses run
against a freshly installed package and disposable loopback host. Run all
witnesses even if a suite fails, preserving synthetic evidence for diagnosis;
fail-fast ordering remains at the CI stage boundary. No test tooling is shipped
as a runtime gem dependency.

## Reviewed baseline

| Witness | Passed | Failed | Skipped |
| --- | ---: | ---: | ---: |
| scim2-tester 0.6.6 raw | 142 | 7 | 8 |
| Fixture-adapted | 163 | 0 | 8 |
| Default lifecycle PATCH diagnostic | 217 | 1 | 0 |
| Opt-in unassigned-active PATCH diagnostic | 218 | 0 | 0 |
| SSOJet Okta | 24 | 0 | 0 |
| SSOJet Entra | 24 | 0 | 0 |
| Independent Entra Emulator | 12 | 0 | 0 |
| Doorkeeper 5.9.10 | 5 | 0 | 0 |

Keep exact IDs and outcomes rather than accept a failure budget. Fail on stale
expected deviations, extra/missing/duplicate checks and changed failure/skip
reasons. Doorkeeper must exit successfully and report 5 tests / 33 assertions.
The baseline gate is not a claim that every raw checker passes. Test-only
fixture adaptation and PATCH discovery override remain outside the runtime.

## Supply chain and execution

Pinned Python wheel hashes, Go module checksums and Doorkeeper archive SHA256
come from the successful isolated export runs. CI uses Python 3.13 on Linux
AMD64, Go 1.24.1 and 1.26.6 and the repository Ruby version. This pins the
external test dependencies, not every toolchain/runner byte or Rails transitive
resolution. Local execution consumes previously verified archives. The remote
workflow must still be run after applying the cumulative patch. GitHub branch
protection and required-check configuration are not modified by this RFC.

## Remaining limits

No real cloud tenant, PostgreSQL concurrency, generic PATCH grammar or
production-scale filtering validation. The second Entra emulator checks group
names, not full member equality. The HTTP bridge and OAuth database are test
fixtures. No production credentials should be passed to the scripts. The
published package remains unchanged; only local test infrastructure changes.
