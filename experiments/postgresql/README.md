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

Status: candidate code syntax checked only. Local PostgreSQL runtime export
was requested but no artifact was available at the time of this change.
Do not claim acceptance, isolation, throughput or latency until a real run
completes. The independent PostgreSQL workflow is the additional gate.
