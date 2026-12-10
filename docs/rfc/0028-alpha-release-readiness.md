# 0028: Alpha release readiness and targeted security review

Status: local draft, unpublished. MIT selected by the maintainer; copyright
notice uses the existing gem authors label, Scimable contributors, and 2026.
Confirm copyright attribution before publishing if a different owner is needed.

## Review scope

Inspected mounted resource and discovery endpoints, authentication and dispatch,
Group and User wire normalization, enterprise references and reverse membership
projection. This is targeted source review and regression testing, not an
independent security audit or proof of complete conformance.

The mounted Groups endpoint allowed malformed display names, member identifiers
and external identifiers to reach a permissive adapter. It also accepted invalid
group snapshots. Two new tests reproduced the issues before the fix. Mounted
Groups now checks labels for type, nonblank value, valid encoding, control
characters and 1024-byte limit; member IDs use the existing mounted resource ID
grammar. Optional external IDs may be null to clear. Invalid client payloads
are rejected before policy and adapter calls; malformed host snapshots fail with
a sanitized 500, including when members are excluded. Duplicate member IDs are
rejected on output. These are bounded alpha policies, not universal SCIM rules.
Existing experimental fixtures and storage-neutral planner are unchanged.

## Remaining risks

- Host authorization and storage are trusted; policies see a principal,
  adapters see scope only. Resource-specific visibility is a host guarantee.
- Host writes may commit before response validation or serialization fails.
  The host must validate snapshots in its transaction and handle retries safely.
- List adapters return complete scoped collections; in-memory filtering and
  pagination do not bound storage reads or memory consumption.
- Host TLS, rate limiting, log redaction, error reporting and durable audit
  must be configured independently. No upstream middleware guarantees.
- Real Doorkeeper, Entra and Okta acceptance and database concurrency remain
  unevaluated. Partial PATCH/filter support is not general conformance.

## Packaging

MIT, README, CHANGELOG, SECURITY and the Rails integration guide are packaged.
No CRMable fixtures or experiment source are packaged. Development-only guide
links may require the source repository. No publication is performed here.
