# ADR 0018: Scoped repository contract

Status: Proposed; do not replace existing adapter callbacks yet.

Every resource lookup, list, write, uniqueness check and cross-resource reference resolution uses the authenticated tenant AND directory binding. A scope-bound repository facade can reduce accidental unscoped queries in optional host integrations. It is not a sandbox and cannot prove arbitrary host code safe. Core remains storage-neutral.

Reference persistence should use scoped constraints and foreign keys, least-privileged database roles and, where suitable, PostgreSQL RLS with transaction-local context. Verify FORCE ROW LEVEL SECURITY, role privileges, connection pool reuse, absent context, rollback, and cross-scope reference rejection. Do not assume RLS is effective for privileged roles or arbitrary SQL. Cross-directory access within one tenant is a separate negative test.

Define local identity uniqueness separately from directory binding uniqueness. External identifiers are not globally unique by default; do not impose one tenant-wide email or externalId policy on every host. Use database constraints matching the documented normalized lookup semantics and map races safely to SCIM conflict responses.

Acceptance: negative read/write/list/reference tests using colliding identifiers, concurrent duplicate creation, rollback, role checks and pool reuse in CRMable. Existing synthetic and PostgreSQL reference tests are bounded evidence, not a production isolation guarantee.
