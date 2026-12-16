# R7 Patch C - protocol and discovery closeout

Status: merged and verified at PR #39; bounded engineering increment complete. Baseline d96525a81048e60ecf4db11612e80e4649a20372 (PR #38 merged, 10/10 PR workflows and 21/21 checks passed).

## Independent diagnostic evidence at Patch B

[Go diagnostic 49585192045](https://github.com/sergii/scimable/actions/runs/49585192045) against installed gem eefd18d used scim2/test-suite 3d80a46970a02ce114efeeb38f3f112b5d736d16, forced filter checks without changing discovery. Runner successfully captured a nonzero upstream result: 10 filter requests, six passed and two failed filter requirements.

- RFC7644-3.4.2.1-L918: GET /?filter=id pr returned 400. C.1 shares the existing bounded root pagination/projection/authorization path between GET and POST, recognizes the required ID presence predicate, and preserves rejection of unsupported filters. This is not general root filtering. Retest independent suite.
- RFC7643-7-L1748: upstream explicitly creates /TestResources with caseExactString before filtering. The synthetic host lacks that custom resource. Setup POST returned 405; case-exact behavior was not evaluated. Add an explicitly configured synthetic TestResource contract in the test harness only and prove matching and non-matching results. Do not add a public default TestResources endpoint or weaken upstream assertions.

C.2: review actual case-exact and root filter outcomes, preserve original reports and trace evidence, then design per-mount capability advertisement. Keep filter and PATCH discovery flags conservative until sufficient evidence and explicit scope. No global conformance claim. Ruby support policy, live provider and production acceptance remain open; release gates unchanged.

## C.2 case-exact fixture

Upstream setup uses two schema memberships, a reserved IETF TestResource core URN and mandatory test extension. Executable custom resources currently accept app-owned single core schemas only; do not weaken the reserved namespace restriction or pretend extension support. Retain the raw suite run unchanged. Add an opt-in synthetic app-owned fixture in the external host and a real SQLite/PostgreSQL custom-resource case-exact test. A separate adapted diagnostic changes only the upstream case-exact test's setup to the supported app-owned schema, preserving its original comparison assertions. Validate HTTP 200 and exact response counts independently in the trace because upstream assertions only check counts when status is 200. Label the result adapted, not a raw conformance pass; custom-resource extensions remain open. No default public endpoint or wire discovery flag promotion.

## C.2 verified evidence

Candidate `72f8b1a7fc098422c64be36c1efb265c8af9f470`: [5/5 preflight](https://github.com/sergii/scimable/actions/runs/49685722862), [raw/adapted diagnostic](https://github.com/sergii/scimable/actions/runs/49685722811). Core 286 runs/27,928 assertions; full Batch 5 source and installed-gem acceptance passed, including custom resource suite 14 runs/225 SQLite assertions and 14/231 PostgreSQL assertions per source/package. Raw 7/8 filter requirements, 10 requests; adapted 8/8, 12 requests and exact count witnesses. Both full upstream runs exit 1. Raw artifact 16948720957 (archive SHA256 e8e46d41b68e09a3764fd998ae7ab5c1a8db21d330b5e7b36bd65853c9769708), adapted artifact 16947283281 (archive SHA256 9e28c12bd177d464e883b34e7738665d9d646ce9e93cfb6e3bbc28e0c2f9e92a); expire Dec 23, 2026. Artifacts not independently downloaded.

## C.3 candidate and advertisement decision

Keep standard general filter/PATCH flags false. Per-resource adapter presence is not attestation. Add detached native/generic bounded contract diagnostics, bounded root GET/POST search metadata, and User active assignment contract. Retain reproducible pinned raw/adapted diagnostic scripts in repository, with setup-only upstream diff and exact candidate archive evidence. Run `bash script/test-go-filter-external raw NEW_OUTPUT_DIR` or `adapted` (Go 1.26.6, Ruby 4.0.10, locked dependencies). A green diagnostic runner captures results; upstream exit and failed requirements are retained. The new script extraction must itself pass preflight. Remaining broad advertisement requires more than this bounded witness.

## Final closeout

PR #39 merged head `660c819c2cd99f4b7c230092ef88ee4c87a14826` into `92e84ef36bb4149e2a31977fa6e0a4e428753419` with exact candidate tree. [Final preflight](https://github.com/sergii/scimable/actions/runs/49686998044) 5/5 and [repository diagnostic](https://github.com/sergii/scimable/actions/runs/49686997980) 2/2 passed. Prior C.3 preflight failed whitespace check before core tests; fixed and reran. Core 287/27,945, credential lab 9/79 per DB. Raw 7/8 and adapted 8/8 filter requirements, 10 and 12 filter requests respectively; both full upstream runs exit 1. Main 8/8 workflows succeeded. See [alpha readiness](r7-alpha-readiness.md) for exact package/audit evidence and open gates. No general filter/PATCH promotion. Permanent scheduling of new diagnostics/credential DB lab remains separate from the temporary exact-candidate runs.
