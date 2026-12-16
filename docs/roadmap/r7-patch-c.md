# R7 Patch C - protocol and discovery closeout

Status: C.1 candidate. Baseline d96525a81048e60ecf4db11612e80e4649a20372 (PR #38 merged, 10/10 PR workflows and 21/21 checks passed).

## Independent diagnostic evidence at Patch B

[Go diagnostic 49585192045](https://github.com/sergii/scimable/actions/runs/49585192045) against installed gem eefd18d used scim2/test-suite 3d80a46970a02ce114efeeb38f3f112b5d736d16, forced filter checks without changing discovery. Runner successfully captured a nonzero upstream result: 10 filter requests, six passed and two failed filter requirements.

- RFC7644-3.4.2.1-L918: GET /?filter=id pr returned 400. C.1 shares the existing bounded root pagination/projection/authorization path between GET and POST, recognizes the required ID presence predicate, and preserves rejection of unsupported filters. This is not general root filtering. Retest independent suite.
- RFC7643-7-L1748: upstream explicitly creates /TestResources with caseExactString before filtering. The synthetic host lacks that custom resource. Setup POST returned 405; case-exact behavior was not evaluated. Add an explicitly configured synthetic TestResource contract in the test harness only and prove matching and non-matching results. Do not add a public default TestResources endpoint or weaken upstream assertions.

C.2: review actual case-exact and root filter outcomes, preserve original reports and trace evidence, then design per-mount capability advertisement. Keep filter and PATCH discovery flags conservative until sufficient evidence and explicit scope. No global conformance claim. Ruby support policy, live provider and production acceptance remain open; release gates unchanged.

## C.2 case-exact fixture

Upstream setup uses two schema memberships, a reserved IETF TestResource core URN and mandatory test extension. Executable custom resources currently accept app-owned single core schemas only; do not weaken the reserved namespace restriction or pretend extension support. Retain the raw suite run unchanged. Add an opt-in synthetic app-owned fixture in the external host and a real SQLite/PostgreSQL custom-resource case-exact test. A separate adapted diagnostic changes only the upstream case-exact test's setup to the supported app-owned schema, preserving its original comparison assertions. Validate HTTP 200 and exact response counts independently in the trace because upstream assertions only check counts when status is 200. Label the result adapted, not a raw conformance pass; custom-resource extensions remain open. No default public endpoint or wire discovery flag promotion.
