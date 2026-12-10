# RFC 0020: Bounded Okta outbound provisioning profile

Status: Local experiment, not live Okta acceptance or certification.

Reference: https://developer.okta.com/docs/api/openapi/okta-scim/guides/scim-20
and https://developer.okta.com/docs/concepts/scim/faqs/.

OIN group PATCH can echo the existing resource ID in a pathless object; AIW
uses full PUT. Accept the echoed ID only when it exactly matches the trusted
route identifier. POST still rejects supplied Group IDs. Never use body IDs as
selectors. Reject mismatches before dispatch, preserving atomicity. The same
matching rule is applied to the unified User PUT. Member and contact display
labels are validated as bounded optional strings and discarded, not treated as
identifiers or grants. Scoped direct-user reference checks remain mandatory.

Okta imports request pages of 100. The original Scimitar Users list helper
reports the requested limit rather than actual returned resource count on a
short page. Unified Users now renders actual itemsPerPage, with bounded integer
startIndex/count, including empty and count-only pages. Users and Groups preserve
stable fixture insertion order while the dataset is unchanged. Concurrent page
mutations and production database ordering remain unverified. The original
standalone Users regression fixture is intentionally unchanged.

Four local tests exercise OIN group PATCH, AIW PUT and user deactivation,
non-authoritative display labels, and import of 101 Users and 101 Groups across
pages with another tenant/directory present. Negative cases include mismatched
IDs, malformed labels, foreign member references and atomic rejection. Existing
userName/displayName equality and direct membership filters remain bounded.
No new runtime source or dependencies. No provider-specific persistence.

Not covered: live OIN/AIW jobs, Runscope or OIN certification, password sync,
User.groups reverse projection, full SCIM filtering/PATCH, all optional provider
attributes, group matching ambiguity policies, or production database ordering
and durable transactions. Do not advertise general PATCH/filter support yet.
Release work should now prioritize extracting a usable optional protocol adapter,
installed-gem acceptance, documented capability boundaries and real provider
acceptance over additional fixture-only functionality.
