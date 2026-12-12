# R2: Security and public API audit (2026-12-12)

Reviewed baseline: `5e378ae7c7df7c247bd1cbbf7d35058844b5c1f1`. R1 main CI 48977034655 and Quint 48977034699 succeeded. Scope: first-party bounded review of declared alpha contracts, selected security-critical runtime paths and existing tests, not independent penetration testing, exhaustive source audit or certification. No new features, dependencies, public API signatures or verification frameworks.

## Findings

| ID | Severity | Finding | Resolution |
|---|---|---|---|
| R2-F01 | P2 correctness | Versioned Group collections canonicalize wire keys to strings before legacy equality validation, so valid displayName/externalId filters may return 500. | Accept both canonical string and original symbol keys during adapter result validation; preserve rejection of nonmatching rows. |
| R2-F02 | P2 input hardening | Malformed UTF-8 Authorization header could raise from the Bearer regex and become 500 instead of 401. Authentication was denied either way; no bypass demonstrated. | Require ASCII header before regex and verifier. Verify resource, discovery and Bulk mounts. |

Focused regression: test/rack_audit_regression_test.rb. Local checkpoint Ruby 3.3.8 / JSON 2.7.2 used only for reproduction, not as a supported runtime or full security test. Baseline affected blobs matched reviewed main. Before fixes: 3 runs, 3 assertions, 2 failures. After: 3 runs, 20 assertions, zero failures/errors/skips. Uploaded fixed and test blobs matched local hashes. Full Ruby 4.0.10 / Rails 8.1 acceptance required on PR before merge. No critical defect confirmed in this bounded review; this is not a claim of absence.

## Acceptance review

| AC | Result | Reviewed implementation and existing evidence | Remaining boundary |
|---|---|---|---|
| AC01 | Bounded evidence | Scope and Authentication; RailsIntegration::Storage scoped relations, composite indexes/FKs; tenant isolation replay, scoped contracts and Batch 3 acceptance. | Host-owned storage, collations, pooled RLS and production isolation not certified. |
| AC02 | Bounded evidence + F02 | Authentication, HttpEndpoint, DirectoryProfiles, OpaqueCredentials, JwtAccess; Batch 4 acceptance tests signature, expiry, rotation, revocation, issuer/client binding and spoofed headers. | Host owns secure issuer configuration, key retrieval, binding, durable revocation and edge limits; real provider lifecycle outstanding. |
| AC03 | Bounded evidence | Provisioning requires explicit policy true; Rack Application static binding, root search reauthentication, Bulk and replay authorization; rack application/provisioning tests and Batch 5 closure. | Trusted Ruby seams are not HTTP inputs; live host policy and deployment remain unverified. |
| AC04 | Bounded evidence | MutationTransaction, Rails storage outer transaction, MutationJournal and ReplayLedger; rack mutation, PostgreSQL, Batch 3/4/5 rollback tests. | Host callbacks must use same real transaction; external side effects, crash/ambiguous commit and production relay require host acceptance. |
| AC05 | Bounded evidence + F01 | Scoped unique indexes/directory lock; Group filter validation, representation ETags and replay; Batch 4 collision guard, Batch 5 conditional-write and concurrent enrollment tests. | All writers must follow locking convention; ETags are content validators, not monotonic revisions; no universal retry guarantee. |
| AC06 | Bounded evidence + F02 | GroupWire strict JSON/128 KiB, filter parser/evaluator budgets, Patch application limits, Bulk 20 operations; wire fuzz, parser and Batch 5 suites. | No exhaustive fuzzing, transport/edge DoS certification or wider grammar conformance. |
| AC07 | Bounded evidence | Error reporting, journal HMAC, telemetry, Cursor AEAD, encrypted replay receipts, diagnostics; error reporting and Batch 4/5 tests. | Host must sanitize original exceptions and protect keys, logs and receipt retention; pseudonyms are not anonymity. |
| AC08 | Reviewed + F01 | Rack-first namespace, legacy Rails alias, explicit RailsIntegration, Provisioning and list contracts, optional enterprise/scale seams, gemspec and integration guide. | No stable 1.0 API promise; general discovery flags remain conservative; no signature changes in R2. |
| AC09 | Locked bundles passed | R1 advisory job 150638314040, run 48976257835: core and Rails passed, bundler-audit 0.9.3, RubySec DB b1a41cd1d1464a317abc560eec50da5e5000af9e, fresh clone at 2026-12-12T12:50:14Z, artifact 16617303616; no ignore exemptions. | Runtime/OS/actions/experimental tooling triage and fresh release scan still required. No dependency changes. |
| AC10 | Classified | threats.yml maps all 13 existing threats to bounded evidence and outstanding requirements. | Independent security review, production evidence and all release gates remain open/partial. |

Existing source/installed reference evidence: merged Batch 5 main CI 48973559956, 861 executions / 40,078 assertions, zero failures/errors/skips. R1 main CI passed subsequently; no runtime changes in R1. The two new focused regressions do not replace full CI. External generic tester still does not exercise independent filter callbacks; no RFC coverage promotion.

## Exit gate

One PR containing the report, threat/evidence reconciliation and the two targeted fixes with regression tests. Required full CI and advisory workflow green before merge. No GA, external audit, production deployment or publication approval implied. R3 live providers and R4 release engineering are separate.
