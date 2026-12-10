# RFC 0024: Explicit mountable discovery

Status: local draft. No provider certification or production deployment.

The optional `scimable/rails` integration exposes `DiscoveryEndpoint`.
Pass the actual configured Users and/or Groups endpoints; their immutable
options select the resource catalog and bounded schema attributes. The host
must mount exactly those resource endpoints at the conventional `/Users` and
`/Groups` subpaths under the same SCIM root. Mount discovery last, since its
Rack mount consumes unmatched paths beneath that root. Do not mount it at the
application root. Discovery does not inspect Rails routes, prove adapter
capabilities or infer authorization to access resources.

```ruby
users = Scimable::Rails::UsersEndpoint.new(
  authentication: authentication, authorize: user_policy, adapter: user_adapter,
  external_ids: true, profile_attributes: true
)
groups = Scimable::Rails::GroupsEndpoint.new(
  authentication: authentication, authorize: group_policy, adapter: group_adapter
)
mount users, at: "/scim/v2/Users"
mount groups, at: "/scim/v2/Groups"
mount Scimable::Rails::DiscoveryEndpoint.new(
  authentication: authentication, authorize: discovery_policy,
  users: users, groups: groups
), at: "/scim/v2"
```

The discovery policy accepts `principal:` and must return literal `true`.
All discovery requests require host-verified credentials and policy approval;
resource adapters are never called. Resource authorization remains independent.
Metadata is deployment configuration, not tenant-specific; use distinct
endpoint instances/mounts if deployments expose distinct configurations.
The host must provide coherent authentication and route layouts. Neither the
endpoint nor its metadata is evidence of a successful provisioning operation.

Supported: GET ServiceProviderConfig, ResourceTypes, ResourceTypes/{id},
Schemas, Schemas/{full URN}. Query parameters and non-GET methods are rejected.
Unknown resources return 404. Responses use SCIM JSON and no-store headers.
Locations are root-relative using Rack SCRIPT_NAME, not the request Host or
forwarded headers. Absolute canonical URI policies are not implemented.

RFC 7643 section 3.1 treats common attributes (including externalId) as
implicit. We describe the externalId option in human-readable schema
metadata, not as a schema-specific attribute or nonstandard capability flag.
Only the enabled, retained profile attributes are described. Compatibility-only
input labels and null reference placeholders are not stored or advertised.
Enterprise schema and User.groups are not exposed by the mountable endpoints.
The general PATCH, filter, bulk, sort, password-change and ETag capabilities
remain false. The OAuth bearer authentication scheme describes the supported
wire transport, not a guarantee that a particular host issues OAuth tokens.
Authenticated discovery is a deliberate security policy; clients requiring
anonymous discovery and full conformance remain unverified.

Tests cover configuration-specific catalogs, exact URNs, explicit access policy,
malformed queries, host-header independence, no adapter access, and isolated
Rails mounting. Repeat mount tests from the installed gem. The separate unified
end-to-end lifecycle with real adapters is still pending. No new dependencies,
remote writes, global configuration, database models or token management.
