# RFC 0026 - Optional Enterprise User extension on the mounted endpoint

Status: local draft; no public release or provider certification.

The installed `Scimable::Rails::UsersEndpoint` accepts `enterprise_attributes: true` (default false), independently of profile attributes and external IDs. Discovery advertises the optional Enterprise User extension only for an enabled Users endpoint. Its schema exposes employeeNumber, costCenter, organization, division, department and manager.value / manager.$ref. The general PATCH and filter capability flags remain false.

## Host contract

The normalized string-keyed User payload and snapshot may contain the extension URN as a key. The host stores the five optional strings and `manager: { "value" => "user-id" }`. No URL is stored. The endpoint accepts an absent/null reference or the exact mount-relative reference matching the ID; other references are rejected, never dereferenced. Responses derive the manager reference from the actual mounted Users path. Client displayName is validated but not persisted or exposed. IDs follow the mounted resource identifier grammar. POST/PUT must declare the extension URN when supplying extension attributes. Omission on PUT clears optional extension data under the existing replacement contract. PATCH supports the entire extension and bounded URN-qualified fields, including manager.value; object-level add/replace merges supplied fields, null/removal clears them. The returned schemas list reflects actual nonempty data.

The host must validate manager existence, scope, self-reference and any organization hierarchy rules inside its write transaction; no independent lookup by the gem can substitute for this. The synthetic unified host validates final staged state, preserves manager relationships on deactivation, and clears them on deletion atomically with group memberships. These are reference host policies, not mandatory production schemas. Manager assignment never grants permissions by itself. No automatic cycle detection, external URL resolution, manager displayName projection, reverse User.groups projection, full SCIM grammar, production database acceptance or provider certification is provided.

## Evidence

Two pure Ruby tests and four unified mounted HTTP tests extend the v25 regression suites. Test the same four mount suites against the privately installed gem outside the source tree. The existing standalone discovery test preserves disabled-by-default coverage. No new gem dependencies or remote writes.
