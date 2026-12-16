# Integration

Ruby 4.0+, JSON 3.2.x or newer within 3.x. Load `scimable/rack` (the old `scimable/rails` entry point is an alias).

## Mount

Supply your own thread-safe verifier, policies and adapters. Mount resources before Discovery.

```ruby
require "scimable/rack"

authentication = Scimable::Authentication.new(verify: credential_verifier)
users = Scimable::Rack::UsersEndpoint.new(
  authentication: authentication, authorize: user_policy, adapter: user_adapter
)
groups = Scimable::Rack::GroupsEndpoint.new(
  authentication: authentication, authorize: group_policy, adapter: group_adapter
)
discovery = Scimable::Rack::DiscoveryEndpoint.new(
  authentication: authentication, authorize: discovery_policy,
  users: users, groups: groups
)

Rails.application.routes.draw do
  mount users, at: "/scim/v2/Users"
  mount groups, at: "/scim/v2/Groups"
  mount discovery, at: "/scim/v2"
end
```


### Single-root mounting

Alternatively, compose the same resource endpoints and discovery at one mount point. This does not change the host contracts below.

```ruby
application = Scimable::Rack::Application.new(
  authentication: authentication,
  authorize_discovery: discovery_policy,
  users: { authorize: user_policy, adapter: user_adapter },
  groups: { authorize: group_policy, adapter: group_adapter }
)

Rails.application.routes.draw do
  mount application, at: "/scim/v2"
end
```

Use either mounting approach, not both. At least one resource configuration is required. Resource hashes accept the same resource-specific options as the standalone endpoints; authentication and error reporting are configured on the application. If enabled, `groups_path` must equal the actual mount prefix followed by `/Groups`. A mismatched mount fails closed. The application also works as a direct Rack endpoint; no Rails dependency is added.

## Host contracts

| Callable | Arguments | Return |
| --- | --- | --- |
| Verifier | `credential` | `AuthenticatedPrincipal` or nil |
| Resource policy | `principal:, scope:, operation:, resource_id:, payload:, query:` | literal `true` to allow |
| Discovery policy | `principal:` | literal `true` to allow |
| Adapter | `scope:, operation:, resource_id:, payload:, query:` | See below |

Construct the principal only after authenticating the bearer credential and resolving a trusted directory binding:

```ruby
Scimable::AuthenticatedPrincipal.new(
  scope: Scimable::Scope.new(tenant_key: tenant_id, directory_key: directory_id),
  actor_ref: integration_ref
)
```

Never derive scope from request attributes. The host owns expiry, revocation, authorization, scoped storage, atomic transactions and audit.

| Operation | Return |
| --- | --- |
| `:list` | `ListResult` with scoped page and filtered total |
| `:fetch` | Snapshot or `NotFound` |
| `:create` | Persisted snapshot with server-assigned ID |
| `:replace`, `:patch` | Persisted snapshot with unchanged ID |
| `:remove` | Successful removal or raise an error |

All adapter snapshots use symbol keys:

```ruby
{ id: "u1", user_name: "ada@example.invalid", active: true }
{ id: "g1", display_name: "Engineering", member_ids: ["u1"] }
```

IDs are immutable ASCII URI segments, 1-256 bytes; never recycle them. Return detached snapshots and validate final state and response shape before committing. A response failure after a host commit cannot roll back that commit.

For `:list`, `query` is an immutable `ListQuery` with one-based `start_index`, `count` (0-100), optional `attribute` and `value`. Scope first, then filter, count and paginate in stable order. Names match using Ruby `casecmp?`; external IDs are case-sensitive. Return exactly the requested page (no rows for count zero), not an entire array:

```ruby
Scimable::ListResult.new(rows: page, total_results: filtered_count)
```

Root search counts selected resource types, then reads only required pages; it has no cross-resource database snapshot guarantee.

## Mutations and options

Use `Scimable::UserData.apply_replacement(snapshot, payload)` for PUT and `apply_patch(snapshot, payload)` for PATCH inside the host transaction. PATCH has symbol operation keys; verbs and paths remain SCIM strings. PUT omission preserves `active` but clears other omitted writable attributes. Default POST omission sets `active: true`. Persist only writable fields, not derived projections.

`GroupChanges` plans direct membership updates; it does not persist or handle optional external IDs. Validate every membership and manager reference in the same scope and transaction. Handle deletion cleanup and uniqueness in the host.

Options are off by default:

| Option | Native fields / responsibility |
| --- | --- |
| `external_ids: true` | `external_id`; safe scoped matching |
| `profile_attributes: true` | `name`, `display_name`, `title`, `locale`, `emails`, `phone_numbers` |
| `enterprise_attributes: true` | `enterprise` (`employee_number`, `cost_center`, `organization`, `division`, `department`, `manager: { value: id }`) |
| `groups_path: "/scim/v2/Groups"` | Derived `group_ids`, never client-writable |
| `allow_unassigned_active: true` | Persist absence distinctly from true; pass the option to both UserData helpers. Null/removal clears status, never grants login. |

Name subfields use snake_case, for example `given_name`. Optional attributes must be supported by the host before enabling their flags. No SCIM attribute automatically grants application access.

## Errors and security

`Unauthorized`, `Forbidden`, `NotFound`, `Conflict` and `InvalidRequest` map to 401, 403, 404, 409 and 400. Unexpected exceptions yield a sanitized 500. Configure `on_error: ->(exception, context) { ... }` on each endpoint; context excludes request data but the exception may contain secrets. Reporter failures do not change the response.

Enforce TLS, limits, credential lifecycle, scoped database constraints, transaction rollback and audit at the host. `Event` describes audit outcomes but does not emit or persist them. See [SECURITY.md](../../SECURITY.md).

## Protocol limits

Equality filters only (`userName`, `displayName`, optional `externalId`); bounded PATCH, including supported Entra-style active strings and filtered email replacement; attribute projection and POST search. Root search supports resource type equality only. Discovery is authenticated and advertises conservative capabilities. References are relative. Body limit 128 KiB, query/credential 8 KiB, 100 PATCH operations, 1,000 members per wire array. The default storage-neutral endpoint profile does not advertise full filter/PATCH grammar. Nested groups and password synchronization are not supported. Opt-in Rails scale features (ETags, sorting, cursor and experimental Bulk) are described below; these are not defaults.

Verify the intended real provider and production host before deployment. The [PostgreSQL experiment](../../experiments/postgresql/README.md) covers core Users and Groups in a disposable database, not a complete production adapter.

### Optional static directory binding

For a SCIM mount dedicated to one directory, pass a trusted configured `Scimable::Scope` as `route_scope:` to `Scimable::Rack::Application.new`. For standalone endpoints, use `authentication.bound_to(scope)`. The verifier checks both keys after credential authentication; an authenticated mismatched credential receives 403. The host must map the route to the correct configured binding; headers and payload fields cannot override it. Leave the option unset for a shared endpoint whose verifier determines scope from each credential. This does not enforce database scoping or implement dynamic route resolution.

### Trusted provider profile (alpha)

The host verifier may construct an AuthenticatedPrincipal with compatibility_profile: :strict_rfc (recommended for new integrations), :entra_id, :okta or :legacy (default for existing alpha integrations). Choose it only from trusted directory configuration. Profiles gate narrowly scoped compatibility normalizations. The Okta profile also handles observed Group PATCH shapes (pathless matching echoed ID and member display metadata) through the authenticated route; it does not relax cross-scope member resolution or general read-only attribute protection. No profile can be selected using User-Agent or request fields. A profile label is not proof of vendor interoperability or full RFC coverage. Existing adapters require no changes.

### Optional mutation unit of work (alpha)

To prepare the complete SCIM response before a database commit, pass a trusted callable as unit_of_work to either resource endpoint, or inside the users and groups configuration hashes of the unified Rack Application. The callback receives scope:, resource_type:, operation: and resource_id:, and must synchronously yield once and return the exact response after the outermost commit succeeds. Request parsing occurs before this boundary; the policy, mutation and response preparation occur inside it. Reads and discovery do not invoke it.

Illustrative ActiveRecord integration (verify against your host and database configuration):

```ruby
unit_of_work = ->(scope:, resource_type:, operation:, resource_id:, &work) do
  ApplicationRecord.connection_pool.with_connection do |connection|
    raise "Unexpected ambient transaction" if connection.transaction_open?

    connection.transaction(&work)
  end
end

users = { authorize: user_policy, adapter: user_adapter, unit_of_work: unit_of_work }
groups = { authorize: group_policy, adapter: group_adapter, unit_of_work: unit_of_work }
```

The example assumes both adapters and any mandatory audit/outbox writes use that same database connection and transaction, with no independent commits. Propagate failures rather than rescuing them into success. Never run asynchronous work inside this callback or repeat its block. A host can use the successful block completion to insert durable metadata before commit; do not persist arbitrary response contents. Scimable detects certain broken invocation contracts but cannot attest transaction behavior, rollback or isolation from a callable. Omitting unit_of_work preserves legacy behavior, including the risk of a serialization error after a committed host mutation. Lost responses after commit still require scoped duplicate prevention and retry handling.

## Optional Rails 8.1 integration (Batch 3)

For the dedicated ActiveRecord-backed directory add the unpublished gem to the
host Gemfile with `require: "scimable/rails/engine"` (and the reviewed local path
or installed package version). This loads the engine before generator discovery.
This loads a thin Rails Engine and generators; it does not replace the Rack protocol
implementation or the historical `Scimable::Rails` alias. The core gem still has
only its JSON runtime dependency. Add Rails and the database adapter to the host's
Gemfile. Tested with Ruby 4.0.10, Rails/ActiveRecord 8.1.4.1, SQLite 3.54.1 and
PostgreSQL 17.12. No broader Ruby/Rails version matrix or live IdP certification. See the [R5 evidence ledger](https://github.com/sergii/scimable/blob/main/docs/roadmap/r5-release-readiness.md) for the verified live Okta lab and unverified Entra.

```bash
bin/rails generate scimable:install
bin/rails db:migrate
```

The install generator writes four dedicated namespaced models (`Scim::Directory`,
`Scim::User`, `Scim::Group`, `Scim::Membership`) under `app/models/scim/`, a
concrete versioned migration and a non-operational initializer. Table names and
composite constraints are unchanged. The classes explicitly name their tables
and need no mixins or callbacks. The generator refuses existing flat model
files, an explicit `app/models/scim.rb`, conflicting generated model contents,
or an existing install migration without all four generated models. Existing
applications can retain their explicit class mappings; manually review any
namespace migration. No silent parallel classes or forced schema migration.
It does not create a directory or credential,
install a permissive policy, modify routes, or map existing login accounts. The optional `scimable:resource users Scim::User` and `scimable:resource groups Scim::Group` generators write editable mapping snippets; the default mapping below can be used directly instead. Supply the host's verified
credential and authorization collaborators explicitly. After migrations, configure
and mount the Rack application in the host's route setup (or build after the
connection pool is initialized):

```ruby
require "scimable/rails/engine"

config = Scimable::RailsIntegration.dedicated(
  authentication: Scimable::Authentication.new(verify: credential_verifier),
  authorize: resource_policy, # receives resource_type: :users or :groups
  authorize_discovery: discovery_policy,
  directory: Scim::Directory, membership: Scim::Membership,
  users: Scim::User, groups: Scim::Group
)

app = config.build(mount_path: "/scim/v2")
Rails.application.config.x.scimable = config
Rails.application.routes.draw do
  mount app, at: "/scim/v2"
end
```

The host must provision each trusted tenant/directory pair before servicing SCIM.
The resource policy receives the existing authenticated dispatch arguments plus
`resource_type:`. The discovery policy remains separate. After configuring a mount,
run `bin/rails generate scimable:doctor` to check the model mapping, shared pool,
non-null columns, unique indexes, and composite foreign keys. Missing constraints
fail mount configuration. The generated migration uses deterministic text collation
for PostgreSQL; if mapping custom tables, the host must preserve that collation and
maintain the same Ruby case-folded label key for every writer.

### Custom mapping versus protocol schema

The dedicated helper is exactly the conventional mapping of the four generated
models; it returns the same Configuration and forwards the same options.
No inferred model constants, automatic routes, credentials, scope or permissive
policies are supplied. For different column names or opt-in mapped profile and
externalId columns, use the existing explicit resource DSL instead:

```ruby
config = Scimable::RailsIntegration.configure(
  authentication: authentication,
  authorize: resource_policy,
  authorize_discovery: discovery_policy,
  directory: Scim::Directory, membership: Scim::Membership
) do |c|
  c.resource :users, model: DirectoryUser, id: :scim_id,
    label: :login, folded_label: :login_key, active: :enabled
  c.resource :groups, model: DirectoryGroup, id: :scim_id,
    label: :label, folded_label: :label_key
end
```

These models must satisfy the same scoped database contract; arbitrary existing
login/account models are not automatically valid adapters. The protocol User and
Group schemas are built by `Protocol::BuiltInSchemas` and selected by configured
endpoint capabilities; `Protocol::SchemaRegistry` resolves their descriptors.
`Protocol::SchemaDefinition` and `ResourceTypeDefinition` construct metadata,
not routes or persistence mappings. A custom descriptor alone does not enable
a custom HTTP resource. Hosts do not need to redeclare the built-in schemas.
Keep protocol metadata, host model mapping, credential verification and
authorization separate.

### Bounded storage contract

* Users: `id`, `userName`, `active`, read-only direct `groups`; Groups: `id`,
  `displayName`, direct User `members`. Explicit User mappings may additionally
  store `externalId` in a nullable string/text column and bounded profile
  attributes in a mapped JSON column; the generated schema and `dedicated`
  helper do not enable these mappings. Enterprise and custom extensions require separate explicit mappings (below).
  Nested groups, custom HTTP resources and implicit host account linking are
  not supported by the reference Rails storage.
* Scoped IDs and case-folded user names are unique per directory. Duplicate Group
  display names are permitted. Memberships have composite foreign keys to both
  scoped resources. The generated schema does not install PostgreSQL RLS; it uses
  explicit scoped queries and relational constraints, not a DB role security boundary.
* All storage models must be distinct tables on the same pool. Use dedicated models
  without callbacks that change scopes, bypass constraints or write elsewhere.
  All other host writers must follow the same directory-lock and folded-key rules.
  No replica reads, role switching, ambient transactions or distributed commits.
* Each request uses a directory transaction. PostgreSQL uses a row lock; SQLite
  uses Rails 8.1's immediate transaction and is intended for local development.
  Commit follows Rack response validation/serialization. No retry of an ambiguous
  commit. Explicit deletion removes direct memberships; `active: false` retains
  memberships. The required storage boolean rejects final unassigned `active`.
  Generic PATCH validates the schema-aware mutation; only explicit trusted profile compatibility rules apply.
* Filters compile through the Batch 2 Arel engine for mapped `id`, `userName`,
  `active`, `displayName`, `groups.value`, `members.value`, and explicitly mapped
  User `externalId`. Unsupported paths
  fail closed. Page and membership materialization stay bounded. General filter
  and PATCH discovery flags remain conservative; no universal RFC conformance claim.

The runnable minimal Rails application is `examples/crmable/rails/application.rb`.
`experiments/batch3/acceptance_test.rb` boots it with disposable credentials and
migrations, drives the mounted API via Rack requests, and tests both real databases.
It is not a deployable authentication server or a modification of the separate
CRMable repository. Do not use acceptance fixture credentials in production.

## Optional enterprise controls (Batch 4)

Explicitly load `require "scimable/enterprise"`. These are bounded opt-in
reference helpers; authentication and authorization are still host-owned.

```ruby
profiles = Scimable::Enterprise::DirectoryProfiles.new([[scope, :strict_rfc]])
verifier = Scimable::Enterprise::OpaqueCredentials.new(
  key: host_fingerprint_key, lookup: current_credential_lookup,
  profiles: profiles
)
rate = Scimable::Enterprise::Budget.new(limit: 100, window: 60)
authentication = Scimable::Authentication.new(verify:
  Scimable::Enterprise::RateLimitedAuthentication.new(verify: verifier, budget: rate))

guard = Scimable::Enterprise::DeprovisionGuard.new(
  budget: Scimable::Enterprise::Budget.new(limit: 10, window: 60))
journal = Scimable::Enterprise::MutationJournal.new(
  key: host_audit_key, audit: persist_audit, outbox: persist_outbox)
```

Pass `deprovision_guard: guard, mutation_journal: journal` to
`RailsIntegration.configure`. Rack-only mounts accept `mutation_journal:` on
resource endpoints with a real `unit_of_work`. Audit/outbox callbacks must write
on that same outer database transaction and return exactly true. Do not deliver
notifications inside the transaction. Use a host-managed shared atomic budget
across workers; the example numbers are illustrative, not recommended limits.
Do not substitute process-local limits for edge rate limiting. Wrap the finished
Rack application with `Enterprise::NetworkAllowlist` using trusted peer metadata,
and optionally `Enterprise::Telemetry` with a host tracer. The default peer is
`REMOTE_ADDR`; it deliberately ignores forwarded headers.

`Enterprise::JwtAccess` supports a restricted RS256 access-token profile with a
host-supplied expiring `JwtAccess::Jwks` snapshot and exact trusted issuer/client/
subject binding. It does not fetch arbitrary URLs or issue tokens. The host
controls key retrieval, revocation and client authorization. See the Batch 4
roadmap for the complete trust boundaries, bounded SDK/formal verification and
reference test scope. No full RFC, live provider or production certification.

## Optional bounded scale features (Batch 5)

Add `scale: true` to `RailsIntegration.configure` to enable content-derived
ETags and mapped sorting for the dedicated Rails directory store. No database
migration is needed. `If-Match` checks a full resource representation under
its write transaction, after mutation authorization and with read permission.
The host must keep the same directory lock through commit. ETags are content
validators, not monotonic revisions or exact operation IDs; identical content
can return the same tag after intervening changes. Full resource responses
include `ETag` and `meta.version`; projected responses omit the HTTP tag unless
identical to the full document. Full conditional GET supports `If-None-Match`.
Conditional projected GET and unsupported conditional headers fail closed.
Only server-generated strong hexadecimal tags (and `*`) are supported for
writes. Other writers must obey the same storage-lock convention.

Use `sortBy=id|userName` on Users or `sortBy=id|displayName` on Groups and
`sortOrder=ascending|descending`. Label order uses the stored Ruby-folded
key and id ascending for ties. Sorting is bounded to configured resource
collection GET and POST `.search` queries; no arbitrary attribute or root sort.

For forward keyset pagination, pass an explicitly configured
`cursor_codec: Scimable::Protocol::Cursor.new(key: host_cursor_key, ttl: 300)`
with a separately managed random 32-byte secret. Request `cursor=` for the first
page, then `nextCursor` with the exact same other query values. Tokens use AES-256-GCM,
bind the tenant/directory, principal, profile, collection and query, and expire.
The host owns key rotation (old tokens become invalid), secure key storage and
clock. Index pagination remains default; cursor order is id ascending only,
with no `startIndex` or sorting combination, no reverse page, no stable snapshot
across writes. Reauthorize every page. `totalResults` is the current count, not
a guarantee of a stable result set. The reference adapter bounds member reads
to 1,000 per resource and 10,000 per page, returning an error rather than truncating.

For experimental bounded Bulk, supply `authorize_bulk: bulk_policy` in the
mount configuration (separate from discovery and per-resource authorization).
Each operation uses its usual transactional adapter and policy; the job is not
one transaction. Accepts only relative Users/Groups resource paths, at most
20 operations and 128 KiB, supported canonical `bulkId` locations, and a
positive `failOnErrors`. Authentication is performed once, subrequests are
bound to that trusted principal, and each write still has its own policy.
Forward dependencies can be scheduled before the referring operation. An optional
`cycle_unit_of_work:` on `Scimable::Rack::Application` must be the exact same
callable as the participating Users endpoint's `unit_of_work:`. It enables
atomic two-phase creation of supported enterprise User manager cycles. Each
strongly connected component is one transaction: create temporary rows without
cyclic manager references, resolve the assigned IDs, reauthorize the complete
resolved create payload and apply ordinary authorized PATCH operations. The
component rolls back on any failure, including journal failure; downstream
operations never receive a rolled-back ID. Both phases' journal events commit
together, and the returned version is the final representation's ETag. Explicit
host policies must permit both staging and final writes; adapters, journals and
all side effects must remain in the same actual transaction. The host may reject
self-management or organizational cycles. Atomic component failures may count
more than one error against `failOnErrors`. A failed component is not retried.
The stock Rails schema has no manager storage or nested Group membership, so
cycles are enabled only on an explicit enterprise-capable host. Unsupported
cycles fail closed. General Bulk discovery remains false; no universal RFC
interoperability or automatic job retry is claimed.

`require "scimable/diagnostics"` loads an offline metadata inspector and
synthetic replay helper. The repository command `script/scim-inspector inspect`
reads a bounded JSON envelope from stdin and outputs only allowlisted metadata;
`script/scim-inspector replay invalid-user` shows a canned dry-run plan. The Ruby
replay API accepts a disposable in-process Rack app and requires explicit
`execute: true`. Never point it at production; it does not accept URLs, arbitrary
recorded requests or real credentials.

`require "scimable/outbound"` loads a bounded command/transport contract.
The host chooses a registered destination and credentials from the scope,
implements secure transport and durable delivery/reconciliation, and supplies
one callable transport. A delivery ID is a correlation hint, not remote
idempotency. Unknown outcomes (including transport exceptions, timeouts,
429 and 5xx) require reconciliation; no automatic retry. No network client,
provider registration or cross-tenant account mapping is supplied.


### Durable production replay (explicit enrollment)

This is a separate Ruby API, not an automatically mounted endpoint and not the
synthetic `Diagnostics::Replay` CLI. It supports original `POST`, `PUT`, `PATCH`
and `DELETE` on configured Users/Groups resource paths, including `If-Match`.
It accepts a bounded JSON envelope with `method`, `path`, `body` (the exact
JSON request body as a string; omit for DELETE), and optional `ifMatch`. No
arbitrary target URL, credentials in the envelope, query, Bulk or network client.

```ruby
require "scimable/rails/replay_ledger"

# Host migration: dedicated table with all five columns NOT NULL and a unique
# index on [:tenant_key, :directory_key, :replay_key]. Use a text receipt column.
# The model must share the storage adapter's actual connection pool.
ledger = Scimable::RailsIntegration::ReplayLedger.new(
  model: ScimReplayReceipt,
  connection_pool: Scim::Directory.connection_pool
)
service = app.production_replay(
  unit_of_work: config.storage.method(:transaction),
  ledger: ledger,
  key: replay_secret, # random stable 32-byte secret, separate from other keys
  root: "/scim/v2",
  authorize: replay_policy # receives principal:, request:, mode:
)
raw = JSON.generate(method: "POST", path: "/Users",
  body: JSON.generate(schemas: [Scimable::Protocol::UserWire::USER], userName: "Example"))
# Create and persist a unique stable request_id before the original execution.
original = service.record(raw: raw, credential: verified_input_token, request_id: request_id)
# Default is dry-run. Explicit replay returns the original committed receipt.
receipt = service.replay(raw: raw, credential: verified_input_token,
  request_id: request_id, execute: true)
```

`record` is only for original, not previously executed requests. Never call
`record` on historical untracked traffic. Reusing the same enrolled key and
identical request returns the saved receipt, without dispatching the resource
mutation again. A changed envelope/actor/profile conflicts; a different scope
cannot read the receipt. `replay` **never dispatches a write**, even when the
receipt is missing (`:unknown`). Successful 200/201/204 responses are encrypted
using AES-256-GCM (with authenticated request fingerprint) and stored in the same
outer resource transaction alongside journal writes. A failed receipt write or
resource failure aborts the mutation transaction; failed responses are not cached.
The original response body and supported headers are returned only after fresh
credential verification and explicit current replay policy. The policy must
check current resource permission for both original calls and receipt reads.
The ordinary resource policy is also required during actual mutation dispatch.
Do not log request objects or full receipts. The ledger stores pseudonymous
keys/fingerprints and encrypted response data, not the original request body.

The host must keep the same secret/key namespace and durable ledger for the
advertised replay lifetime, retain unique keys and never recycle a request ID.
Changing keys, removing receipts, split database transactions, or out-of-band
resource writers invalidate any exactly-once claim. Retention, access controls,
backups, secret rotation/migration, table size quotas, and incident response
are host-owned. The same directory-lock discipline as the resource adapter is
required. The reference ledger checks the active connection/constraints but
cannot prove arbitrary host transaction callbacks committed. No automatic retry
of unknown remote outcomes, or retroactive guarantee for untracked production
requests. The original `record` method can be retried with the identical key
under the documented atomic storage contract; `replay` is lookup-only. Tests
cover both SQLite and PostgreSQL, including competing enrollment, rollback,
receipt integrity, authorization, conditional updates and original receipts
for deleted resources. The reference implementation is not a production audit.

### Opt-in enterprise User persistence (Patch A)

The explicit User mapping may include `enterprise: :scim_enterprise, manager_id: :scim_manager_id` together. The host supplies a non-null JSON/JSONB column for the supported enterprise string attributes and a nullable string/text manager ID column with a composite foreign key `[tenant_key, directory_key, scim_manager_id]` referencing `[tenant_key, directory_key, scim_id]` on the User table. Use a restrictive (non-cascading) foreign key and a scope+manager index for production workloads. Do not persist transport URLs or fetch remote references. The generated dedicated schema remains unchanged. Explicit mapping enables EnterpriseUser schema discovery and bounded CRUD/PATCH. Manager assignment is scoped, must reference an existing distinct user, and deletion of a referenced manager is rejected until references are removed. This prevents implicit mutations of other Users without corresponding mutation events. Generic enterprise/profile filters, automatic cycle resolution and arbitrary custom schema persistence are separate work. No general PATCH/filter flag promotion.

### Opt-in custom User extensions (Patch A)

Use `Protocol::SchemaDefinition.define` to declare a custom schema and map it with `extensions: :scim_extensions, extension_schemas: [descriptor]` on the User resource. Provide a non-null JSON/JSONB column. Discovery, create/replace/read, URN-qualified projection and generic PATCH share the registered descriptor. The bounded executable subset accepts optional read-write/default-returned attributes without uniqueness constraints: primitive values (not references), and one level of complex attributes. Unsupported descriptor characteristics fail at configuration, rather than silently accepting metadata-only fields. Custom extension namespaces may reuse core attribute names without overriding core fields. Unknown keys and invalid values fail closed. This does not add arbitrary custom resources, custom extension queries, reference resolution or write-only/immutable/required extension semantics. Empty optional extensions are removed on persistence. Existing generated tables are unchanged.

### Bounded document filters (Patch A)

An optional User mapping keyword `document_filter_limit: 100` (integer 1..500; default nil) enables the existing schema-bound evaluator for persisted profile, enterprise and custom extension paths on small directories. Existing mapped scalar/relationship SQL filters stay unchanged. A mixed expression uses the same canonical evaluator for all mapped operands; value paths correlate on the same item. Unsupported paths are rejected, and oversized scopes return SCIM tooMany rather than partial results. Counts and pages are computed over the complete bounded scoped match set. This intentionally materializes a bounded directory under the existing directory lock; it is not a scalable JSON indexing solution. R6.12 must evaluate SQL/indexed alternatives and budgets before production use. General filter advertisement remains conservative.

### Custom resource types (bounded)

Register a core schema and a host-owned model explicitly:

```ruby
device_schema = Scimable::Protocol::SchemaDefinition.define(
  id: "urn:example:scim:schemas:core:2.0:Device", name: "Device"
) do |s|
  s.attribute "displayName", required: true
  s.attribute "enabled", type: "boolean"
end

config.custom_resource "Device", endpoint: "/Devices", schema: device_schema,
  model: Scim::Device, document: :scim_document, document_filter_limit: 100
```

The table must have non-null tenant_key, directory_key, scim_id and JSON/JSONB
document columns, a scoped unique index on the ID and a scoped directory foreign
key. It must share the same connection pool as the dedicated models. Policies
receive the registered resource name as resource_type (e.g. "Device").
CRUD, PATCH, discovery, projection and bounded document filters use the shared
protocol and transaction contracts. Custom resource extensions, references,
non-read-write attributes, uniqueness policies, Bulk, ETags and sorting are not
enabled by this mapping. No migrations or business models are generated.

### Explicit lifecycle configuration

```ruby
config.lifecycle :users,
  created: :scim_created_at,
  modified: :scim_modified_at,
  map_write: ->(operation:, profile:, **) {
    operation == :create ? profile.merge("title" => "Verified") : profile
  },
  after_write: ->(scope:, resource_type:, operation:, resource_id:) {
    # Insert an application outbox record on the same database connection.
    true
  }
```

Timestamp mapping requires two distinct non-null datetime columns, with an
application-owned migration/backfill for existing rows. The mapped timestamps
are server managed, included in response metadata, and cannot be PATCHed.
Direct writes update lastModified on mapped content changes, including group
membership changes made through the Group endpoint. Indirect projection
changes (for example, a User's groups following a Group write) do not update
the other resource's timestamp. Use the existing version contract for
representation validation.

The map_write hook is deliberately limited to the User profile mapping. It
receives a detached canonical profile and must return a complete valid profile.
Identity, active status, references, and memberships are not hook outputs.
after_write runs for successful direct create/replace/patch/remove attempts
(including no-op writes) within the directory transaction, after persistence
and before response commit. It must return exactly true; rejection or an
exception rolls back writes on that connection. No network calls, external
side effects or nested SCIM operations inside hooks; use a transactional outbox.
The host owns hook code, its authorization semantics, and its connection choice.
Use :users, :groups, or a registered custom resource name for after_write and
timestamps. No generic custom mutability or arbitrary model callbacks are added.

## Embedded integration (explicit opt-in)

Dedicated remains the default. Existing `configure/resource`, `dedicated`
and Rack APIs remain valid. Embedded is a per-built-mount decision, not an
authentication profile, security tier, or request parameter.

```ruby
class DirectoryAssignment < ApplicationRecord
  include Scimable::Model

  scim_resource :user, id: :scim_id, folded_label: :email_key,
    ownership: :directory_assignment, delete: :destroy_assignment do |m|
    m.attribute :userName, maps_to: :email
    m.attribute :active, maps_to: :enabled
    m.attribute :externalId, maps_to: :external_id
    m.attribute :name do |n|
      n.attribute :givenName, maps_to: :first_name
      n.attribute :familyName, maps_to: :last_name
    end
    m.attribute :emails, maps_to: :emails_json
  end
end

team = Scimable::RailsIntegration::EmbeddedMapping.define(:group,
  model: DirectoryTeam, id: :scim_id, folded_label: :name_key,
  ownership: :directory_assignment, delete: :destroy_assignment) do |m|
  m.attribute :displayName, maps_to: :name
end

config = Scimable::RailsIntegration.configure(
  integration_mode: :embedded,
  authentication: authentication, authorize: policy,
  authorize_discovery: discovery_policy, deprovision_guard: deprovision_policy,
  directory: Directory, membership: DirectoryTeamMembership
) do |c|
  c.embedded_resource DirectoryAssignment
  c.embedded_resource team
end

app = config.build(mount_path: "/scim/v2")
```

Both declaration forms compile to the same immutable mapping. The host must
supply directory-owned rows (not shared accounts), stable string IDs, scoped
unique indexes, directory and membership composite FKs, and one DB pool.
DELETE destroys the directory assignment after explicit policy and guard;
it must never delete a shared login. There is no linking by email/externalId.
Only mapped User attributes are discovered and persisted. Nested name and
whole contact JSON collections use the same shared validator/PATCH engine.
Mapped document filters are bounded (1..500 scoped records). No dynamic
attribute mapping, arbitrary transformations, custom resources or enterprise
extensions in embedded mode in this increment. Membership column names
remain tenant_key, directory_key, group_id, user_id; scope column names fixed.
Use database migrations/backfill to establish constraints, not runtime DDL.
Existing host callbacks remain trusted host code, not security guarantees.

```sh
bin/rails generate scimable:install --mode=embedded
bin/rails generate scimable:resource users DirectoryAssignment --mode=embedded
bin/rails generate scimable:doctor --mode=embedded
```

Embedded install emits non-operational guidance only, no duplicate SCIM
tables or business-model edits. Dedicated install remains unchanged.
A mode switch is an explicit data/identity migration with review, not a
configuration toggle. Rebuild a mount on Rails reload; do not retain an
adapter pointing at obsolete model classes. Cross-mode shared acceptance, reload and concurrency verification passed in
Patch C. See docs/roadmap/r6-patch-c.md for the tested scope; the host owns
rebuild wiring and external writer locking.

### Optional immutable scalar profile attributes

Pass `immutable_profile_attributes: ["title"]` to `RailsIntegration.configure`
for a mount that maps that field. Supported names are `displayName`, `title`,
and `locale`; embedded must explicitly map each selected field. Default is
an empty list. Discovery and generic PATCH share the immutable descriptor.
A field can be assigned once; repeating its value is allowed, changing or
removing an assigned value is rejected. PUT omission preserves it; explicit
null or empty string in PUT is rejected. POST may leave it unassigned.
Storage checks the final value after lifecycle mapping within the transaction.
External writers and other mounts must enforce equivalent policy; this is not
a database-level constraint. Do not mount conflicting policies on the same
records. Arbitrary nested/collection/extension mutability and write-only,
returned and uniqueness policies remain unsupported.


## Experimental managed static bearer credentials (R7)

For dedicated generated storage only. Existing host-owned verifiers remain supported. After the base install, run `bin/rails generate scimable:credentials` and `bin/rails db:migrate`. This adds app-owned `Scim::ProvisioningClient`, `Scim::ClientCredential` and `Scim::CredentialEvent` models; it does not create any clients, credentials or routes.

Configure `Scimable::RailsIntegration::CredentialStore` with those models, `Scim::Directory`, a separately protected random HMAC key (at least 32 bytes), its version, `Enterprise::DirectoryProfiles`, and an explicit operator authorization callable. Keep the key stable while any corresponding credentials are in use; key rotation is not implemented. Set `Rails.application.config.x.scimable_credential_store` and `config.x.scimable_credential_operator` (a trusted callable returning an authenticated operator reference). Do not authorize an operator from a supplied environment string. Create the directory and its client explicitly through reviewed host administration, including its actor reference. Mount using `Authentication.new(verify: store.verifier)` and separate operation/discovery authorization as before.

    bin/rails scimable:credentials:create TENANT=tenant-a DIRECTORY=okta CLIENT_ID=client-a ACTOR_REF=provisioner EXPIRES_AT=UNIX_EPOCH_SECONDS
    bin/rails scimable:credentials:revoke TENANT=tenant-a DIRECTORY=okta CLIENT_ID=client-a CREDENTIAL_ID=PUBLIC_ID
    bin/rails scimable:doctor

Create emits the secret once to stdout; use only a protected operator terminal, not CI logs, shell tracing, shared transcripts or command-line arguments containing the token. Configure the Okta test app with the HTTPS SCIM base URL and bearer secret; test connection and sandbox provisioning. Revoke and confirm the next request fails authentication. Expiry is mandatory (maximum 90 days); overlapping credentials may be explicitly created and individually revoked. Client disable invalidates credentials on subsequent requests. The repository requires a primary connection, scoped foreign keys, unique indexes and outermost credential transactions; the audit event is written in the same transaction. Do not use with a stale read replica or custom writers that bypass the locking and immutability convention. No credential rotation task, OAuth token endpoint, Basic, WIF or production readiness is claimed. Live Okta quickstart verification remains open.


### Optional unassigned User lifecycle (experimental)

The Rails adapter defaults to a non-null boolean `active` as before. An explicit `allow_unassigned_active: true` on a built dedicated or embedded mount requires a nullable mapped boolean with no database default and an explicit deprovision guard. Review and version the host migration yourself; the gem does not change existing tables. Do not share the same mapped table with a mount requiring non-null active. With this option, POST omission or null is unassigned; PUT omission preserves existing state, explicit null clears it; PATCH remove/null clears it; only an explicit true assigns active. Unassigned is stored as SQL NULL and omitted from SCIM representations. A transition from true to false or unassigned calls the deprovision guard within the mutation transaction. The host authorization and access-grant reconciliation must treat ONLY true as active; nil is not a grant, and group membership alone must not grant access. This contract does not cancel in-flight sessions, change CRMable's existing boolean storage or certify any host's authorization policy. Discovery remains conservative.


### Credential overlap rotation and metadata listing (experimental)

    bin/rails scimable:credentials:list TENANT=tenant-a DIRECTORY=okta CLIENT_ID=client-a
    bin/rails scimable:credentials:rotate TENANT=tenant-a DIRECTORY=okta CLIENT_ID=client-a CREDENTIAL_ID=OLD_PUBLIC_ID ACTOR_REF=provisioner EXPIRES_AT=UNIX_EPOCH_SECONDS GRACE_SECONDS=3600

List returns bounded JSON (LIMIT 1-100, AFTER public credential cursor) without plaintext or fingerprints. Host operator authorization must explicitly allow `:list` and `:rotate` (rotation additionally supplies `grace_seconds`). Rotation atomically issues a new one-time secret and shortens the old expiry to the earlier of existing expiry or requested grace (1 second to 7 days, strictly before new expiry). Revoked, expired and previously rotated predecessors cannot rotate. Keep audit events: the rotate event is the durable single-rotation marker. Copy the replacement secret to the provider, confirm a successful request and revoke the predecessor early if appropriate. If the new secret output is lost, explicitly revoke that credential and enroll again; there is no recovery. This rotates static bearer secrets, not HMAC keys, OAuth client secrets or JWT keys. Host writers must preserve the scoped lock and append-only audit convention.


### Okta sandbox quickstart (managed bearer)

1. Use a trusted local checkout of Scimable in a Rails 8.1 app with `require: "scimable/rails/engine"`. Run `bin/rails generate scimable:install`, `bin/rails generate scimable:credentials`, then `bin/rails db:migrate`.
2. Create a sandbox directory and client through trusted host administration. Configure the credential store, stable protected HMAC key, directory profile `:okta`, trusted operator provider, and explicit authorization callbacks as described above. Mount the built dedicated adapter at `/scim/v2` over HTTPS; no routes are added automatically. Never use a blanket production allow policy.
3. Run doctor and create a directory-bound bearer token with an explicit expiry. Keep the secret out of logs. In a disposable Okta SCIM integration, configure the base URL and HTTP Header bearer authentication, then test API credentials and enable only required provisioning operations. Test create, update, deactivate and Group push where supported. Confirm a second directory cannot retrieve or mutate the first directory's resources.
4. List metadata, rotate with a bounded grace window if needed, verify the new token, and explicitly revoke the predecessor. Confirm revoked-token requests fail with 401. Delete synthetic resources after acceptance.

This is a sandbox checklist, not evidence of a new live Okta run. Fresh installed Rails exercises the local protocol and tasks with synthetic credentials. Use host-owned authorization and TLS; production readiness, real provider validation and release approval remain separate.


### Bounded root GET and POST search

The SCIM root accepts GET with index pagination and projection, and POST `/.search` with the corresponding SearchRequest document. Both accept an omitted filter, `id pr` (all valid resources have an ID), or the bounded selector `meta.resourceType eq "User"` (or another registered resource type). Other root filters return invalidFilter; per-resource filters remain separate. Every selected collection is authenticated and authorized before returning a response, including counts; denied collections fail the request without a partial ListResponse. The root search is not a cross-resource snapshot transaction; concurrent count drift fails rather than claiming a consistent result. No general multi-resource filtering or discovery promotion is claimed.


Trusted host diagnostics: `app.capabilities.feature_status` includes per-resource bounded native/generic adapter contracts, bounded root search methods and filters, and User active-assignment contract. None constitutes a per-directory authorization result or independent attestation. Standard ServiceProviderConfig remains conservative; do not use diagnostics to infer broad RFC compliance.
