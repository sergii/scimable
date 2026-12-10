# Security policy

## Status

Unpublished alpha candidate. No released versions or security support window
are established. Do not expose to real directories before applicable gates pass.

## Reporting

Report suspected vulnerabilities privately to the repository maintainer.
If private vulnerability reporting is available on GitHub, use it. Do not
post credentials, real user data, exploit details or production logs in a
public issue. A private reporting channel and response commitments have
not yet been verified or established by this work.

## Trust boundary

The host verifies credentials on every request, binds them to a trusted
organization and directory, authorizes each operation, and enforces scope
in every persistence lookup and write. It owns atomic transactions,
uniqueness, session revocation, TLS, rate limits, redaction and audit
persistence. Scimable cannot verify these guarantees by inspecting a
callable. Do not treat SCIM profile data as verified login credentials or
as application permissions.

The mounted API uses no-store responses and sanitizes host errors. It cannot
control upstream middleware or host logging. Configure sensitive-data
filtering, safe error reporting and resource limits before deployment.
Without the optional unit_of_work callback, response serialization can fail
after a committed host write. When configured correctly, the callback encloses
mutation, snapshot validation and eager response serialization in the host's
outermost transaction. The host must verify that its adapter and mandatory
audit writes participate in that transaction, propagate failures and handle
ambiguous commit outcomes and lost responses safely. The library cannot prove
transaction behavior from a callable.

## Release gates

- Verify production host storage, scoped queries, concurrency and rollback.
- Verify real token expiry, revocation and directory binding.
- Exercise the intended Entra/Okta integrations with real providers.
- Confirm the private reporting channel, release process and dependency review.
- Review protocol limitations against the intended deployment profile.

No external audit or security certification is claimed.
