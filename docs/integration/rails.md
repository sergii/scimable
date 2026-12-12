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

Equality filters only (`userName`, `displayName`, optional `externalId`); bounded PATCH, including supported Entra-style active strings and filtered email replacement; attribute projection and POST search. Root search supports resource type equality only. Discovery is authenticated and advertises conservative capabilities. References are relative. Body limit 128 KiB, query/credential 8 KiB, 100 PATCH operations, 1,000 members per wire array. No full filter/PATCH grammar, bulk, nested groups, ETags or password sync.

Verify the intended real provider and production host before deployment. The [PostgreSQL experiment](../../experiments/postgresql/README.md) covers core Users and Groups in a disposable database, not a complete production adapter.

### Optional static directory binding

For a SCIM mount dedicated to one directory, pass a trusted configured `Scimable::Scope` as `route_scope:` to `Scimable::Rack::Application.new`. For standalone endpoints, use `authentication.bound_to(scope)`. The verifier checks both keys after credential authentication; an authenticated mismatched credential receives 403. The host must map the route to the correct configured binding; headers and payload fields cannot override it. Leave the option unset for a shared endpoint whose verifier determines scope from each credential. This does not enforce database scoping or implement dynamic route resolution.

### Trusted provider profile (alpha)

The host verifier may construct an AuthenticatedPrincipal with compatibility_profile: :strict_rfc (recommended for new integrations), :entra_id, :okta or :legacy (default for existing alpha integrations). Choose it only from trusted directory configuration. The current profile affects only whether the narrow existing string-boolean active PATCH normalization is permitted. No profile can be selected using User-Agent or request fields. A profile label is not proof of vendor interoperability or full RFC coverage. Existing adapters require no changes.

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

For the dedicated ActiveRecord-backed directory use `require "scimable/rails/engine"`.
This loads a thin Rails Engine and generators; it does not replace the Rack protocol
implementation or the historical `Scimable::Rails` alias. The core gem still has
only its JSON runtime dependency. Add Rails and the database adapter to the host's
Gemfile. Tested with Ruby 4.0.10, Rails/ActiveRecord 8.1.4.1, SQLite 3.54.1 and
PostgreSQL 17.12. No broader Ruby/Rails version matrix or live IdP certification.

```bash
bin/rails generate scimable:install
bin/rails db:migrate
bin/rails generate scimable:resource users ScimUser
bin/rails generate scimable:resource groups ScimGroup
```

The install generator writes four dedicated models, a concrete versioned migration
and a non-operational initializer. It does not create a directory or credential,
install a permissive policy, modify routes, or map existing login accounts. The
resource generator writes an editable mapping snippet. Supply the host's verified
credential and authorization collaborators explicitly. After migrations, configure
and mount the Rack application in the host's route setup (or build after the
connection pool is initialized):

```ruby
require "scimable/rails/engine"

config = Scimable::RailsIntegration.configure(
  authentication: Scimable::Authentication.new(verify: credential_verifier),
  authorize: resource_policy, # receives resource_type: :users or :groups
  authorize_discovery: discovery_policy,
  directory: ScimDirectory,
  membership: ScimMembership
) do |c|
  c.resource :users, model: ScimUser, label: :user_name,
    folded_label: :name_key, active: :active
  c.resource :groups, model: ScimGroup, label: :display_name,
    folded_label: :name_key
end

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

### Bounded storage contract

* Users: `id`, `userName`, `active`, read-only direct `groups`; Groups: `id`,
  `displayName`, direct User `members`. No profile/enterprise/externalId storage,
  nested groups, custom HTTP resources, or implicit host account linking.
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
  Generic PATCH is strict; legacy provider coercions are not added to this path.
* Filters compile through the Batch 2 Arel engine for mapped `id`, `userName`,
  `active`, `displayName`, `groups.value`, and `members.value`. Unsupported paths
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
