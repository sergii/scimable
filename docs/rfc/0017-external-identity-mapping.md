# RFC 0017: Scoped external identity mapping

Status: local reference experiment; not a public runtime API.

Reference: RFC 7643 section 3.1, https://www.rfc-editor.org/rfc/rfc7643.html#section-3.1.
`id` is the service-provider identifier; `externalId` is optional, client-assigned,
case-exact and read-write, scoped to the provisioning domain. The server must not
invent an externalId. The specification leaves uniqueness to the client. This
fixture therefore permits duplicate values even for the same resource type and
scope; equality lookup returns all matches, never silently selects one.

The unified test host interprets the authenticated tenant/directory pair as the
provisioning domain. Users and Groups have independent resource collections.
Changing the username, display name or externalId must not change the server ID
or implicitly link, merge, transfer or grant access to another resource.

## Bounded reference profile

- POST, GET, PUT, PATCH and scoped `externalId eq "..."` lookup for both resources.
- Case-sensitive values; case-insensitive filter attribute name. Filter applied
  before pagination. No combined filter or generalized filter grammar.
- An omitted value on PUT, explicit null, or remove PATCH clears the attribute.
  This is the reference host's replacement policy, not a universal host rule.
- Non-null inputs must be nonblank valid strings, at most 1024 bytes, without
  control characters. The length/character limits are local policy, not RFC limits.
- Group metadata stays in the synthetic host, outside the pure membership planner.
  Its changes share the host snapshot transaction and are discarded on failure.
- DELETE removes the live mapping. Reusing a client ID is not proof of identity
  and must not restore old access. No automatic account matching is implemented.
- `externalId` is a common attribute in RFC 7643, not a resource-specific schema
  extension. General filter/PATCH support remains unadvertised. Standalone Users
  and Groups experiments retain their previous limited profiles.

## CRMable follow-up

The host owns durable storage, indexed scoped lookup, database collation,
concurrency, retention, matching policy and authorization. If CRMable requires a
unique external key, document it as a host policy and reject ambiguous matches;
do not impose it as a generic Scimable requirement. Account linkage must never
be inferred from a client identifier alone. Protect external identifiers as
potential personal data; do not emit raw values in security logs by default.

The current implementation is in-memory and does not establish production
transaction, database, concurrency or actual Entra/Okta acceptance guarantees.
No new gem runtime dependencies or production routes.
