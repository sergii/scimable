# Batch 10: wire fuzzing, full-checkout mutation audit and proof expansion

Local Linux x86_64, Ruby 4.0.10, Mutant 0.17.0, Quint 0.35.0,
Lean 4.35.0, Rails 8.1.4.1. Previous full, Quint and unified CI passed.
Offline source export run 48475812459 / artifact 16368048456: archive
and metadata checksums passed; verified all 222 tracked blobs of commit
67ed29cfc8c9dbb57df5f496b5c7c55425d89983. Unlike earlier partial-checkout
batches, local unit and Rails source suites used the full checkout.

## First production correction: JSON Unicode scalar validation

Ruby 4.0.10 with JSON 2.18.3 accepts an isolated low surrogate escape
(e.g. U+DC00) as an invalid UTF-8 Ruby string even when the raw JSON bytes
are valid UTF-8. Before the fix, both GroupWire.patch and UserWire.patch
could raise ArgumentError for that decoded path. Invalid strings in keys,
nested values and embedded equality-filter literals also escaped the initial
raw-byte check. Two new fuzz tests failed on the original code.

GroupWire.parse_json now validates the encoding of every decoded string,
including object keys and arrays, and raises JSON::ParserError for invalid
scalars. Existing callers map that failure to invalidSyntax, invalidFilter
or invalidPath. UserWire uses the same parser for embedded literals.
No new runtime dependency or change to valid Unicode, supported SCIM grammar,
or host persistence contract. This is a parser-version compatibility fix:
Rails uses JSON 3.2.0, which already rejects the isolated surrogate. Both new
mounted HTTP regressions pass on the original code under that Rails bundle
and after the fix; do not claim a reproduced HTTP 500 on that bundle.

Seeded fuzz suite: 4 tests / 3300 assertions, 1000 generated valid-JSON
payload combinations, 508 candidate Unicode scalar points (surrogates
excluded), explicit surrogate boundary cases, preservation of inputs.
All passed after the fix. No shrinking or exhaustive grammar claim.
Full Ruby unit suite: 123 tests / 26135 assertions, no failures/errors/skips.
Full Rails source suite: 201 tests / 4007 assertions, no failures/errors/skips.
Rails offline bundle lock matched the checked-out lock; package checksums
passed; frozen offline install succeeded (67 gems). HTTP cases verify 400
invalidSyntax, no host adapter dispatch and preserved stored resource.

## Full-checkout mutation audit

Original unit tests explicitly annotated in a temporary copy. Mutant loads
all tests, selects by class coverage annotations. Light operators. Completed
runs, no timeouts:

| Subject | Killed | Total | Alive |
| --- | ---: | ---: | ---: |
| Authentication | 106 | 110 | 4 |
| AuthenticatedPrincipal | 64 | 68 | 4 |
| Provisioning (original tests) | 300 | 380 | 80 |
| Provisioning (added boundary tests) | 341 | 380 | 39 |
| GroupChanges | 536 | 669 | 133 |

Provisioning gained four tests (37 assertions) for callable collaborators,
missing credentials before resolver, exact forwarding of all operation
arguments and shape rejection before dispatch. No Provisioning code changed.
A combined 1227-mutation run was interrupted; independent class runs were
complete. Reproduced final Provisioning count with run-core-mutation. The
previous GroupMemberships 299/319 result is separate batch-9 evidence.
UserWire singleton module_function instrumentation is still unresolved;
no mutation score claimed for UserWire, GroupWire, or the full gem.

## Veil

Expanded GroupPlan proof file to prove validMembers and disjointDelta.
Actual local Quint-to-Veil-to-Lean command with both invariants exited 0,
26865 ms, both properties reported proved and Every proof checks. These
are model proofs. TenantIsolation's prior Prop/Bool encoding error is still
unresolved; no claim that it is proved, no weakening of the model to obtain
a pass. Unified report still excludes Veil as an evaluated gate.

## Architecture

RFC 0038 proposes Quintable as orchestration/evidence tooling, retaining its
strict replay kernel until quint_driver API and malformed-input parity have
been verified. No new gem release, repository, runtime dependency or merge.
