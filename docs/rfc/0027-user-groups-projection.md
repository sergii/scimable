# RFC 0027: Optional read-only User.groups projection

Status: local draft, bounded implementation.

## Contract

RFC 7643 section 4.1.2 defines `groups` as read-only; membership changes go through Group resources. See https://www.rfc-editor.org/rfc/rfc7643.html#section-4.1.2 and RFC 7644 sections 3.3, 3.5.1, 3.5.2.

`Scimable::Rails::UsersEndpoint.new(..., groups_path: "/identity/scim/Groups")` opts in. The default is nil. The configured path is a trusted application-relative collection URI with an initial slash, no trailing slash, dot segments, query, fragment or external origin. Configure the effective deployed prefix, including any Rack mount prefix. Discovery requires the Groups endpoint and the same-root `/Groups` layout when this feature is enabled. It cannot inspect host route registration.

Every successful User snapshot (list, fetch, create, replace, patch) must include a string-keyed `group_ids` array of distinct direct Group IDs, including `[]` for no visible memberships. The host computes this projection from its authoritative membership relation within the authenticated tenant/directory and applicable visibility policy, including for mutation responses. The host must not persist client-supplied groups or a duplicate membership store. No extra cross-resource adapter lookup is performed by Scimable. The scoped adapter contract does not carry principal-specific visibility by default; enable the projection only where the host can guarantee that every authorized User response can expose the returned Group IDs. The User endpoint policy does not independently invoke the Groups endpoint policy.

The endpoint validates ID syntax and uniqueness, emits `value`, `$ref` and `type: direct`, and never serializes the internal `group_ids` key. Invalid or missing projection data fails with a sanitized 500; the gem cannot infer transaction rollback from a malformed success snapshot. POST and PUT ignore supplied `groups` when enabled; case-insensitive duplicate attributes are rejected. PATCH addressing `groups` or its subpaths rejects the entire operation with `mutability`. Disabled projection retains the existing strict request behavior and omits the attribute from discovery.

## Verification and limits

Unified Rails fixture computes projection from staged scoped Group rows under its existing lock. Tests cover direct membership updates/deletion, deactivation, scoped reads, forged write fields, rollback, read-only metadata, custom mount prefix, invalid snapshots and invalid path configuration. No nested or indirect membership, group labels, groups filtering, attribute projection queries or production database query optimization are added. List materialization and response size remain host scaling considerations. Actual Entra/Okta/Doorkeeper acceptance remains unverified. No commits, pushes or deployments.
