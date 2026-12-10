# RFC 0031: Bounded SCIM response attribute projection

Status: local alpha candidate, not published.

RFC 7644 sections 3.9 and 3.10 define attribute selection. RFC 7643 defines the common attributes and returned characteristics. `id` and `schemas` remain in resource responses; `meta` is part of the default set. See https://www.rfc-editor.org/rfc/rfc7644.html and https://www.rfc-editor.org/rfc/rfc7643.html.

## Decision

Apply `Protocol::AttributeProjection` to validated, already-public mounted User and Group documents, after filtering and pagination. Do not project untrusted adapter rows, change the host query or persist projections. Keep list envelopes and create Location headers unchanged. GET and successful POST/PUT/PATCH resource responses accept one projection parameter. DELETE and discovery still reject query parameters. Support comma-separated, case-insensitive attribute paths, nested complex and multi-valued attributes, the core schema prefix, and the enabled Enterprise extension namespace. Ignore unknown syntactically valid attributes or namespaces; never expand the enabled schema. Reject malformed paths, conflicting parameters, and excessive sizes before invoking the host. Bound paths to 100 and 2048 bytes each within the existing 8192-byte query bound. A whole-attribute selection takes precedence over nested selections. No filtered paths or arbitrary extension schema support. Only currently implemented attributes can be projected.

The public document is already sanitized by the endpoint, including opt-in attributes and scoped direct group membership. Projection is not an authorization boundary. The host remains responsible for visibility, transaction guarantees and group membership integrity.

## Independent verification

Baseline v31 (scim2-tester 0.6.6, unmodified checker): 52 passed, 69 failed, 8 skipped. Candidate: 112 passed, 9 failed, 8 skipped. All 60 failing User GET/list projection checks now pass. The four Group GET projection checkers and two Group search checkers fail before executing the intended projection because their generated member references do not identify existing Users. A Group replacement similarly uses an unknown member. Do not weaken scoped membership validation or report these checks as passing. Mounted Group projection is exercised by local acceptance with valid membership. Two User POST search checks remain unsupported; all eight generic PATCH checks remain skipped because discovery conservatively advertises PATCH false. This is not complete RFC conformance. Independent mock-idp v0.1.0 Okta and Entra profiles are also repeated. No real cloud tenants or production persistence tested.

No remote writes, commits, gem dependencies or publication in this revision.
