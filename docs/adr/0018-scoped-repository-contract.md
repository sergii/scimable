# ADR 0018: Scoped repository contract

Status: Proposed; do not replace existing adapter callbacks yet.

Every resource lookup, list, write, uniqueness check and cross-resource reference resolution uses the authenticated tenant AND directory binding. A scope-bound repository facade can reduce accidental unscoped queries in optional host integrations. It is not a sandbox and cannot prove arbitrary host code safe. Core remains storage-neutral.

Reference persistence should use scoped constraints and foreign keys, least-privileged database roles and, where suitable, PostgreSQL RLS with transaction-local context. Verify FORCE ROW LEVEL SECURITY, role privileges, connection pool reuse, absent context, rollback, and cross-scope reference rejection. Do not assume RLS is effective for privileged roles or arbitrary SQL. Cross-directory access within one tenant is a separate negative test.

Define local identity uniqueness separately from directory binding uniqueness. External identifiers are not globally unique by default; do not impose one tenant-wide email or externalId policy on every host. Use database constraints matching the documented normalized lookup semantics and map races safely to SCIM conflict responses.

Acceptance: negative read/write/list/reference tests using colliding identifiers, concurrent duplicate creation, rollback, role checks and pool reuse in CRMable. Existing synthetic and PostgreSQL reference tests are bounded evidence, not a production isolation guarantee.

## v3 clarification: collision and uniqueness

SCIM must not implicitly link an existing local account to a new directory using email, verified domain, externalId or similar profile claims. Reject identity collisions with a non-disclosing 409 uniqueness response where appropriate. Linking is a separate audited host workflow with explicit ownership verification, authorized migration and session/access review. Database uniqueness constraints must reflect the host identity model and authenticated directory namespace; do not prescribe a universal tenant-only externalId key. A conflict response is duplicate prevention, not a replay of an earlier response. Do not promise every provider will recover from conflict identically; test actual integration behavior.

Reference: [RFC 7644 §3.3 and §6.2](https://www.rfc-editor.org/rfc/rfc7644.html#section-3.3).
