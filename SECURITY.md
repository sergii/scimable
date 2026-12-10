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
Response serialization can fail after a host write. The host must validate
snapshots within its transaction and handle retries safely.

## Release gates

- Verify production host storage, scoped queries, concurrency and rollback.
- Verify real token expiry, revocation and directory binding.
- Exercise the intended Entra/Okta integrations with real providers.
- Confirm the private reporting channel, release process and dependency review.
- Review protocol limitations against the intended deployment profile.

No external audit or security certification is claimed.
