# RFC 0023: Explicit Rails Users mount

Status: local draft. No production deployment or provider certification.

`require "scimable/rails"` exposes `Scimable::Rails::UsersEndpoint` alongside
Groups. Both use an internal ResourceEndpoint for credential verification,
route and query parsing, scoped authorization and sanitized error responses.
Mount explicitly in the host router, using separate resource-specific policy
and persistence callables. No global configuration or automatic routes.

```ruby
mount Scimable::Rails::UsersEndpoint.new(
  authentication: authentication,
  authorize: user_policy,
  adapter: user_adapter,
  external_ids: true,
  profile_attributes: true
), at: "/scim/v2/Users"
```

The adapter uses the existing Provisioning keyword contract. User snapshots
have string keys `id`, `userName`, `active`, and optional enabled attributes.
IDs are server-assigned and immutable. POST/PUT payloads contain normalized
string-keyed attributes without wire metadata. PATCH payloads contain an
ordered `:operations` array of validated string-keyed op/path/value hashes;
apply `Scimable::Protocol::UserWire.apply_patch(snapshot, payload)` within the
host transaction, validate uniqueness and persist the entire result or none.
The helper does not mutate the input during application, but does not promise
fully detached copies of untouched nested attributes. The adapter must return
detached snapshots and never expose secrets as supported attributes. Only
allowlisted response attributes are serialized; metadata and location are
constructed by the endpoint. `Scimable::Conflict` represents a host uniqueness
conflict and maps to 409/uniqueness. Other failures follow the common endpoint.

Core attributes are required in snapshots; omitted active on POST/PUT defaults
to true, explicit null is rejected. Optional fields are cleared on PUT if
omitted by the client; the host must implement this replacement policy.
Optional externalId and bounded profile attributes are disabled by default.
UserName equality is case-insensitive, externalId equality is case-exact.
Pagination is bounded to 100 and currently filters a scoped in-memory list.
Full SCIM filter grammar, projections, filtered contact PATCH, enterprise
extension/manager mapping, reverse User.groups, and cross-resource transaction
coordination are not yet part of the mountable endpoint. Enterprise manager
references in existing protocol helpers assume a fixed path; do not expose them
through custom mount paths before defining a trusted resource URL contract.
The host owns access lifecycle, deletion semantics, auditing and transactions.
No inferred login/email verification, permissions, database or token storage.

The separate Rails mount tests use synthetic storage only. Repeat them with
the actual built gem installed outside the source tree. The old Users/Groups
and unified Scimitar experiments remain unchanged. Real identity providers and
production persistence remain unverified. No new declared gem dependencies.
