# Integrating Scimable with Rails

**Status:** unpublished alpha candidate (`0.0.1.alpha1`). This guide describes the v27 mounted API, verified locally on Ruby 4.0.10 and Rails 8.1.4.1. The candidate is MIT-licensed. It is not a production deployment guide or a claim of SCIM certification. Read the release gates below before enabling provisioning for a real directory.

## 1. Install the candidate

From the Scimable source tree, build the package with `gem build scimable.gemspec`. In a separate Rails application, install the resulting package from a trusted local artifact:

```sh
gem install --local /path/to/scimable-0.0.1.alpha1.gem
```

In that application's Gemfile, declare the candidate version:

```ruby
gem "scimable", "0.0.1.alpha1"
```

Run `bundle install --local` if all application dependencies are already installed. The alpha has not been published by this work. Do not assume that RubyGems has this version. The gem requires Ruby >= 4.0 and declares JSON `~> 3.2` as its only runtime gem dependency. The optional Rack mounting layer is tested with Rails 8.1.4.1 provided by the host. Core-only applications may `require "scimable"`; the canonical transport entry point is `require "scimable/rack"`. The existing `require "scimable/rails"` and `Scimable::Rails` names remain aliases for compatibility.

## 2. Implement the host boundary

Scimable does not generate Rails models, migrations, routes, OAuth clients, job queues or audit tables. The host supplies six callables. All must be thread-safe, and must consult current authorization and credential state rather than cache a successful authentication indefinitely.

| Collaborator | Call signature | Expected result |
| --- | --- | --- |
| Credential verifier | `call(credential)` | Exact `Scimable::AuthenticatedPrincipal` or nil for invalid credential |
| User policy | `call(principal:, scope:, operation:, resource_id:, payload:, query:)` | Literal `true` to allow |
| Group policy | Same as User policy | Literal `true` to allow |
| Discovery policy | `call(principal:)` | Literal `true` to allow |
| User adapter | `call(scope:, operation:, resource_id:, payload:, query:)` | Scoped normalized User snapshot(s), or successful removal |
| Group adapter | Same as User adapter | Scoped normalized Group snapshot(s), or successful removal |

Build a principal only after the host has verified the bearer credential and resolved a trusted binding to a tenant and a provisioning directory. For example, after verification, host code can construct:

```ruby
Scimable::AuthenticatedPrincipal.new(
  scope: Scimable::Scope.new(
    tenant_key: integration.organization_id.to_s,
    directory_key: integration.directory_id.to_s
  ),
  actor_ref: "integration:#{integration.id}"
)
```

`integration` is a host-owned, already verified directory binding, not a Scimable model. Never derive it from client-supplied tenant IDs, emails, query parameters or payload fields. Use opaque non-secret actor references. Expiry, revocation, audience, permitted grant type, directory enablement and operation permissions must be enforced by the host. See the [draft CRMable Doorkeeper integration](../../examples/crmable/identity/README.md) for a provider-specific example (tested with doubles only). Other token providers can implement the same interface. Do not catch a provider outage and return an authenticated principal.

## 3. Mount Users, Groups and Discovery

The following route configuration assumes the six named host callables have already been constructed. It enables all currently available optional attributes; enable each only after implementing its host contract. Keep unrelated application routes. Resource endpoints must precede discovery, which handles remaining paths under the common SCIM root. Do not mount discovery at the application root.

<!-- BEGIN VERIFIED MOUNT EXAMPLE -->
```ruby
require "scimable/rails"

root = "/identity/scim"
authentication = Scimable::Authentication.new(verify: credential_verifier)
users = Scimable::Rails::UsersEndpoint.new(
  authentication: authentication,
  authorize: user_policy,
  adapter: user_adapter,
  external_ids: true,
  profile_attributes: true,
  enterprise_attributes: true,
  groups_path: "#{root}/Groups"
)
groups = Scimable::Rails::GroupsEndpoint.new(
  authentication: authentication,
  authorize: group_policy,
  adapter: group_adapter,
  external_ids: true
)
discovery = Scimable::Rails::DiscoveryEndpoint.new(
  authentication: authentication,
  authorize: discovery_policy,
  users: users,
  groups: groups
)

Rails.application.routes.draw do
  mount users, at: "#{root}/Users"
  mount groups, at: "#{root}/Groups"
  mount discovery, at: root
  # Keep existing application routes here.
end
```
<!-- END VERIFIED MOUNT EXAMPLE -->

The mount root can be changed to `/scim/v2`, for example. Use the actual deployed path, including any external Rack mount prefix, for `groups_path`. Discovery describes the supplied endpoint instances and expects the conventional `/Users` and `/Groups` subpaths. It does not inspect the host router. A Users-only deployment may omit the Groups endpoint and pass only `users:` to discovery; leave `groups_path` nil. Discovery always needs an independent policy. All endpoints require a verified bearer credential.

## 4. Implement adapter operations

The host adapter gets normalized operations, not raw JSON or bearer tokens. The adapter does **not** receive `principal:`; the policy does. For principal-specific visibility, choose a host design that can enforce it without assuming an extra adapter argument. In particular, only enable User.groups if every permitted User response may expose the projected group IDs.

| Operation | Input | Return |
| --- | --- | --- |
| `:list` | scope and validated `Scimable::ListQuery` | `Scimable::ListResult` with a bounded page and filtered total |
| `:fetch` | scope and resource_id | One scoped snapshot or `Scimable::NotFound` |
| `:create` | scope and normalized payload | Persisted snapshot with new server-assigned ID |
| `:replace` | scope, resource_id and normalized replacement | Persisted snapshot, same ID |
| `:patch` | scope, resource_id and ordered normalized operations | Persisted snapshot, same ID |
| `:remove` | scope and resource_id | Successful removal, or raise an error |

All calls include the five adapter keywords. For a mounted list request, the
policy and adapter receive the same immutable `Scimable::ListQuery`. Its
`start_index` is one-based, `count` is 0..100, and the optional `attribute`
is `:user_name`, `:display_name`, or `:external_id` with a string `value`.
Only equality is supported. User/group names use Ruby `casecmp?` semantics;
external IDs are case-sensitive. The host must implement equivalent matching,
not assume an arbitrary database collation is equivalent.

Apply the authenticated tenant/directory scope before any filter or count.
Count all matching records before pagination, choose a stable order, and
materialize only the requested page. Return detached snapshots:

```ruby
Scimable::ListResult.new(rows: page, total_results: filtered_count)
```

For `count: 0`, return no rows and the filtered total. The page must contain
exactly `min(count, max(total_results - start_index + 1, 0))` rows. Do not
return a raw Array: the mounted layer rejects it instead of silently falling
back to full collection materialization. It validates each returned snapshot,
page length, duplicate IDs and filter membership, but cannot verify that the
host counted or scoped the relation correctly. `Scimable::Testing::ListPage`
is an in-memory reference for synthetic fixtures only, not a production DB
adapter. Root search counts each selected type, then fetches only the necessary
User/Group pages in that order. If a fetched total differs from its earlier
count, the endpoint fails closed. This is not a multi-resource database
snapshot or a guarantee against concurrent changes.

Never return unscoped rows. Persist each mutation atomically, check uniqueness and references inside that transaction, and ensure the returned snapshot is valid before committing. A malformed success snapshot can produce an HTTP 500 after a host commit; the endpoint cannot roll that transaction back.

### Users: symbol-keyed snapshots

```ruby
{
  id: "user-42",
  user_name: "ada@example.invalid",
  active: true,
  external_id: "EMP-42",
  name: { given_name: "Ada" },
  group_ids: ["group-7"]
}
```

`:id` and `:user_name` are mandatory in every returned User snapshot; `active` must be an actual boolean unless the explicit unassigned-status option below is enabled. Optional keys must match enabled capabilities. `group_ids` is required (even if empty) only when `groups_path:` is configured. Return independent snapshots, not mutable model-owned structures. IDs must be immutable and satisfy the mounted endpoint's ASCII URI-segment grammar (1–256 bytes, first character alphanumeric, underscore or hyphen; subsequent characters may also include dot or tilde). Do not recycle deleted IDs. POST defaults omitted `active` to true in the default profile. PUT clears other omitted writable fields but preserves an omitted `active`: the normalized replacement payload deliberately omits that key. Apply `Scimable::UserData.apply_replacement(previous_snapshot, payload)` inside the host transaction; never merge a PUT with a fresh create default. This is an adapter contract change from earlier alpha candidates. PATCH provides `{ operations: [...] }` with symbol-keyed operations (`:op`, `:path`, optional `:value`); verbs and SCIM paths remain protocol strings. Nested values use native keys; use `Scimable::UserData.apply_patch(previous_snapshot, payload)` within the host transaction, validate final state, persist the whole result or none. Exclude derived group data from writes. No automatic email verification, login change or permission grant follows a SCIM attribute update.

### Groups: symbol-keyed snapshots

```ruby
{
  id: "group-7",
  display_name: "Engineering",
  member_ids: ["user-42"],
  external_id: "TEAM-7"
}
```

Group replacement payloads use `:display_name`, `:member_ids` and optional `:external_id`; PATCH carries ordered normalized hashes under `:operations`. `Scimable::GroupChanges` is a storage-neutral planner for names and direct membership changes, not a transaction manager. It does not accept `:external_id`; the host must handle that optional field separately, atomically with the rest of the batch. Validate `display_name`, membership references, optional external IDs and final state before writing. A member resolver must check existence in the same tenant and directory, inside the host transaction. Group deletion must not delete users. Host user deletion must handle membership and manager references consistently with its chosen lifecycle policy.

### Optional capabilities

| Option | Host requirement |
| --- | --- |
| `external_ids: true` (Users/Groups separately) | Store client-owned externalId within scope; case-sensitive matching. No global uniqueness requirement; define a matching policy and reject unsafe ambiguous account linking. |
| `profile_attributes: true` (Users) | Retain `:name`, `:display_name`, `:title`, `:locale`, `:emails`, `:phone_numbers` with bounded validation and replacement/PATCH semantics. |
| `enterprise_attributes: true` (Users) | Retain `:enterprise` with `:employee_number`, `:cost_center`, `:organization`, `:division`, `:department` and optional `manager: { value: id }`. Validate manager exists in scope and hierarchy policy inside the transaction. |
| `groups_path: ...` (Users) | Derive `group_ids` from authoritative direct memberships on every successful User snapshot. Read-only projection; never accept client group assignments via Users. |

All are off by default. A manager reference is stored as an internal User ID; the endpoint emits the reference using its mount path. Neither manager nor group assignment automatically grants application roles. The host defines how deactivation affects organization membership, sessions and access tokens; deactivation must not globally disable unrelated organization accounts. `externalId` and `userName` are not substitutes for the immutable server ID.

Mounted Group labels and enabled external IDs must be nonblank valid strings of at most 1024 bytes without control characters (null clears an optional external ID). Member IDs use the same URI-segment grammar as resource IDs. Invalid client fields are rejected before adapter dispatch; invalid returned snapshots yield a sanitized 500. Validate final state and response snapshots inside the host transaction: a response error after a successful host write does not roll that write back.

## 5. Errors, audit and operational safety

| Host error | Mounted HTTP response |
| --- | --- |
| `Scimable::Unauthorized` | 401, Bearer challenge |
| `Scimable::Forbidden` | 403 |
| `Scimable::NotFound` | 404 |
| `Scimable::Conflict` | 409, `uniqueness` |
| `Scimable::InvalidRequest` | 400, `invalidValue` |
| Unexpected exception | Sanitized 500 |

Use 404 for absent or inaccessible resource IDs where hiding existence is required. Never expose SQL errors, request bodies or credentials. A 500 may represent an uncertain outcome: reconcile against current scoped state before retrying. Resource and discovery policies are independent.

Scimable supplies a versioned `Scimable::Event` vocabulary, not automatic audit emission, durable storage or delivery. Record actual committed outcomes at the host transaction boundary; retain denied/failed attempts separately. PaperTrail and Audited may cover model changes but do not automatically supply a complete provisioning audit trail. Use an outbox only when the host needs reliable external delivery. Classify opaque references as sensitive where appropriate. Configure the optional `on_error: ->(exception, context) { ... }` on Users, Groups and Discovery endpoints. Only unexpected exceptions handled as 500 are reported. The immutable context includes a generated correlation ID, resource type, operation (when known) and coarse stage; it never contains the Rack environment, credential, principal, resource ID, body or query. The original exception may itself contain sensitive data: sanitize before exporting to external telemetry. The callback must be thread-safe; its StandardError failures do not affect the response. Root search failures are reported by Discovery, not by each underlying resource. Arrange host-side monitoring, credential redaction and incident response before deploying. Enforce TLS, request-size limits before buffering, rate limits, and safe Rails middleware behavior. Use scoped database constraints and concurrency tests, not merely application-level checks.

## 6. Smoke test the host

Use a disposable directory, a short-lived dedicated test credential supplied via a secure mechanism, and a non-production endpoint. Do not commit tokens or enable shell tracing. These requests illustrate the supported wire shapes (the base URL and token are host-provided). The token appears in curl's process arguments; use a protected curl config or equivalent credential handling when process visibility is a concern.

```sh
curl --fail-with-body --silent --show-error \
  -H "Authorization: Bearer ${SCIM_TOKEN}" \
  -H 'Accept: application/scim+json' \
  "${SCIM_BASE_URL}/ServiceProviderConfig"

curl --fail-with-body --silent --show-error \
  -H "Authorization: Bearer ${SCIM_TOKEN}" \
  -H 'Content-Type: application/scim+json' \
  -d '{"schemas":["urn:ietf:params:scim:schemas:core:2.0:User"],"userName":"ada@example.invalid","active":true}' \
  "${SCIM_BASE_URL}/Users"

curl --fail-with-body --silent --show-error --get \
  -H "Authorization: Bearer ${SCIM_TOKEN}" \
  --data-urlencode 'filter=userName eq "ada@example.invalid"' \
  "${SCIM_BASE_URL}/Users"
```

Verify the created ID is stable and that another tenant/directory cannot find or mutate it. Verify credential revocation, denied operations, invalid batches, group membership updates, deactivation and deletion cleanup. For reusable group contract tests, see `Scimable::Testing::GroupAdapterContract` and its [fixture example](../../test/group_adapter_contract_test.rb). Run it against disposable real host data with the intended database and transactions. The synthetic [unified mounted acceptance suite](../../experiments/rails/unified_mount_test.rb) demonstrates the full configuration, including Enterprise and reverse projection, but is not a production adapter to copy.

## 7. Capability limits and release gates

| Feature | Current mounted profile |
| --- | --- |
| Users/Groups CRUD and PATCH | Bounded grammar, not full SCIM RFC 7644 |
| Entra-style User PATCH | Case-insensitive `"true"`/`"false"` strings for `active` are normalized to JSON booleans; `replace emails[type eq "…"].value` is available with profile attributes enabled. No match returns `noTarget`; other filtered paths remain unsupported. Assigned `active` values in POST, PUT and returned snapshots still require actual booleans. |
| User equality filter | `userName` (case-insensitive), optional `externalId` (case-sensitive) |
| Group equality filter | `displayName` (case-insensitive), optional `externalId` (case-sensitive) |
| Projection | Users and Groups `attributes` / `excludedAttributes` on GET and mutation responses; comma-separated attribute paths, nested subattributes, core and enabled Enterprise URNs; `id` and `schemas` retained. Also available in POST search bodies as arrays; no filtered projection paths. |
| POST search | `/Users/.search`, `/Groups/.search`, and `/.search` under the SCIM root. SearchRequest schema, JSON integer pagination and projection arrays. Root search supports no filter or `meta.resourceType eq "User"` / `"Group"`; requires discovery policy plus each selected resource list policy and matching authenticated identity. No partial response on denial. |
| Pagination | Host-filtered total and stable bounded pages; maximum 100 rows; count-only requests supported |
| Memberships | Direct User membership only; no nested/indirect groups |
| Discovery | Authenticated, configuration-derived; general PATCH/filter/bulk/sort/password/ETag flags false |
| Resource references | Relative paths, no absolute canonical URL policy |
| Input bounds | 128 KiB JSON body, 8 KiB authorization/query, 100 PATCH operations, 1000 Group members per wire array; additional field bounds |

The following are **not evaluated** for production: production Doorkeeper configuration (actual 5.9.10 client-credentials issuance and revocation tested with SQLite on v31), real Microsoft Entra and Okta jobs/validator, actual PostgreSQL/MySQL transactions and concurrency, production-sized directories, full SCIM grammar, and compatibility with hosts requiring absolute references or unauthenticated discovery. SSOJet mock-idp v0.1.0 independently exercised the mounted installed gem over loopback HTTP (24/24 checks for Okta and 24/24 for Entra). Emulator results and local provider-shaped requests are not certification. Real host acceptance and security review must precede production deployment. The package is MIT licensed and remains an unpublished alpha candidate. Do not publish until the owner approves the public API, license, documentation, and release criteria.

Further reading: [host boundary](../adr/0015-scimable-host-boundary.md), [Groups mount](../rfc/0022-explicit-rails-groups-mount.md), [Users mount](../rfc/0023-explicit-rails-users-mount.md), [Discovery](../rfc/0024-mountable-discovery.md), [Unified acceptance](../rfc/0025-unified-installed-acceptance.md), [Enterprise](../rfc/0026-enterprise-extension-mount.md), [User.groups](../rfc/0027-user-groups-projection.md). Later RFCs supersede earlier statements where capabilities changed.

Generic PATCH discovery remains conservative (`patch.supported: false`). The
bounded endpoints still accept the documented PATCH operations. General filter
and value-path grammar is not implemented. The diagnostic flag is test-only.

### Optional unassigned administrative status

By default, `active` must stay assigned; PATCH remove returns `mutability`
and explicit null is invalid. This is a known bounded-profile deviation.
Hosts that can represent an unassigned administrative status may explicitly
set `allow_unassigned_active: true` on UsersEndpoint. The adapter must pass
that same option to `UserData.apply_patch` and `UserData.apply_replacement`,
persist absence distinctly from true, and enforce authorization and lifecycle
policy in the same host transaction. An unassigned SCIM status must never
implicitly grant access or reactivate an account. In this mode omitted POST
status, explicit null, and PATCH removal produce an absent attribute; omitted
PUT status preserves the existing assignment. Snapshot absence is serialized
as absence, not a boolean or null. Do not enable this option for hosts whose
models default a missing value to true. No change to host login enforcement is
provided by the gem. See RFC 0035.
