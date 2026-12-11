# PostgreSQL reference host (experimental)

Core Users (`user_name`, `active`) and direct Groups only. No optional
external IDs, profiles, Enterprise attributes, reverse group projection,
real authentication provider, audit pipeline or production connection pool.
This is an acceptance fixture, not an installed Scimable runtime dependency.

Use a fresh disposable database named `scim_lab`. As its privileged setup
role, execute `schema.sql`, create a separate non-owner login with neither
SUPERUSER nor BYPASSRLS, and grant it USAGE on `scim_lab` and SELECT, INSERT,
UPDATE, DELETE on its tables. Never grant TRUNCATE to the application role.
Pass distinct connection URLs as `SCIM_LAB_ADMIN_URL` and `SCIM_LAB_APP_URL`.
The tests and benchmark truncate the fixture tables. Do not use real data.

With Ruby 4.0.10 and pg 1.7.1, JSON 3.2.0, Rack 3.2.9, Minitest 6.1.0:

    ruby -Ilib experiments/postgresql/acceptance_test.rb
    ruby -Ilib experiments/postgresql/benchmark.rb

The fixture uses parameterized queries, composite scoped primary and foreign
keys, forced RLS and transaction-local scope settings. RLS protects against
missing scope predicates when using the limited role; a trusted SQL client
can set another scope, so it is not a credential or authorization system.
All reference adapter writes cooperate with a per-directory advisory lock.
Reads use repeatable-read transactions to keep each count and page coherent.
Root search still spans independent requests; no global snapshot is claimed.
Name keys use Ruby Unicode case folding and C collation, not database lower().
The benchmark includes connection establishment and uses warm sequential
samples of synthetic users. It does not model production latency, concurrency,
query plans under all distributions, or large group membership payloads.

Status: limited acceptance passed on PostgreSQL 17.12 and Ruby 4.0.10
locally and on the independent PostgreSQL service runner. See [RESULTS.md](RESULTS.md)
for measured results, provenance, and coverage limitations. This is not a
production-ready database adapter.

## Optional outer mutation transaction

The reference adapter accepts a shared PostgresReferenceTransaction. Pass the same owner as unit_of_work to the Rack resource endpoints so writes and eager response preparation share one transaction. The factory must return a fresh connection; the owner keeps its active connection fiber-local, checks both scope keys, rejects nested outer units, and closes the connection on exit. Do not use this experimental owner as a production pool. The owner handles known SQL conflicts and detects a COMMIT command that actually rolled back; ambiguous network outcomes remain possible and must not be automatically retried. The acceptance script includes transaction_test.rb and runs the prior HTTP suite with the outer owner. Focused database tests cover actual rollback on JSON serialization, deferred commit failure, scope mismatch, nesting, aborted COMMIT and duplicate prevention after discarding a response. This is not an exact response replay or a live IdP test.

## Experimental filter query compiler

PostgresReferenceFilterQuery consumes bounded source text through the core schema compiler and maps its bound expression to a fixed relational layout. It returns ordered IDs and total_results from one scoped read transaction (repeatable read when no ambient reference transaction is active). It supports User id/userName/active, Group id/displayName and direct members/value predicates, including correlated EXISTS. No profile, custom schema, timestamp or numeric storage mapping is provided. Values and scope are bound parameters; table/column/operator expressions are fixed; no user-controlled identifiers or LIKE wildcards. Text comparisons use the existing C-collated, Ruby case-folded name_key column; maintaining that key is a host obligation. U+0000 text literals and unsupported mappings fail closed. The reference database's FORCE RLS and explicit tenant/directory predicates cover both resources and membership correlation. Two-second per-statement timeout; count <=100 and bounded index; no production query-cost guarantee, no automatic fallback, no Rack integration. Only use the fixed minimal built-in schema configurations and fresh scoped reference connection. The acceptance suite includes filter_query_test.rb and compares both result IDs and counts against the memory evaluator, including Unicode, literal metacharacters, correlated value paths and reused IDs across directories.

## Generic Group PATCH reference persistence

PostgresReferencePatchQuery is a separate reference-only host seam, not an HTTP endpoint. It uses the generic Patch::Application on canonical minimal Group snapshots, inside MutationTransaction and PostgresReferenceTransaction. The scoped read, pure mutation, label update, membership delta, readback and eager JSON serialization share the same transaction. The caller must already have authenticated and authorized the operation. Composite foreign keys and FORCE RLS enforce the existing reference database scope; no provider or production authorization is implemented here. A reference to an absent or foreign member raises InvalidRequest from the transaction owner, rolling back earlier writes. Existing member IDs are compared exactly; the SQL set delta avoids rewriting unchanged relationships. A per-statement timeout is not a whole-request budget. The new acceptance tests exercise successful persistence, late invalid operations, cross-directory and cross-tenant references after prior SQL writes, serialization failure and missing group IDs. They are loaded by acceptance_test.rb. No Rack capability changes.

## Generic HTTP filter integration

Mount PostgresReferenceAdapter as both adapter and filter_adapter for the minimal User/Group endpoints. The FilterListQuery path consumes the endpoint's bound plan without reparsing source text, rejects mismatched resource types and unsupported SQL mappings, and executes count, page ID selection and native snapshot materialization on one scoped connection. A fresh list transaction is REPEATABLE READ READ ONLY; an existing ambient transaction inherits its isolation level, not a new repeatable-read guarantee. Batched row and membership materialization preserves SQL page order. At most 100 page rows, 1,000 memberships per group and 10,000 memberships per page; over-budget materialization is an error, never a truncated successful response. SQL statement_timeout is two seconds per statement, not a total request deadline. Existing fixed mappings, C-collated case-folded keys, FORCE RLS and composite references remain prerequisites. Only the minimal relational lab schema is supported; no generic profile, custom extension or timestamp storage mappings. General filter.supported remains false. Six new HTTP tests are loaded by acceptance_test.rb; they cover differential ID/count/page results, projection, correlated membership, reused scope IDs, rejected predicates and authentication, a concurrent committed write between page selection and materialization, and membership bounds.

## Opt-in generic HTTP Group PATCH

Configure the Group endpoint with patch_adapter: PostgresReferencePatchQuery.new(transaction: transaction), and unit_of_work: transaction, using the same PostgresReferenceTransaction instance as the legacy adapter. The Rack endpoint parses the bounded raw document using its own mounted schema, passes an immutable prepared mutation through the existing policy gateway, and encloses authorized adapter invocation, native snapshot validation, projection and eager response serialization in its outer unit of work. The reference callback requires an already active scoped write connection and never starts a separate transaction. It applies the prepared mutation to the actual current snapshot, persists minimal Group attributes and membership deltas, and returns the native readback. Unsupported stored fields reject; cross-scope references fail via existing composite foreign keys and RLS. The standalone reference query entry point remains available. This is a reference-only minimal Group integration, not a general User/extension storage adapter or a production security certification. Six new HTTP database tests are loaded by acceptance_test.rb. General patch.supported remains false.

## Opt-in generic HTTP User PATCH

Use PostgresReferenceUserPatch.new(transaction: transaction) as the User patch_adapter, with the same explicit unit_of_work and scoped reference transaction. The callback locks the existing row, applies the mount-bound prepared mutation, validates the final minimal User shape and assigned boolean lifecycle, updates user_name/name_key/active, and returns native readback. The reference schema has active NOT NULL. A final unassigned active is rejected with mutability; it is never implicitly mapped to true or false. Explicit true and false assignments are supported, subject to host authorization. Temporary unassignment within an atomic document followed by explicit reassignment is not externally observable and is not independently forbidden by this final-state validation. Generic PATCH uses strict JSON boolean typing for all credential profiles; legacy provider compatibility is unchanged. This does not implement session revocation, login enforcement, account deletion, group removal on deactivation, or provider-specific lifecycle policy. Memberships are preserved. Unsupported final storage attributes fail closed. The seven new acceptance tests are loaded by acceptance_test.rb. General discovery flags remain false.
