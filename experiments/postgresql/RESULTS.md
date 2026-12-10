# PostgreSQL reference acceptance evidence - 2026-12-10

Ruby 4.0.10, PostgreSQL 17.12 (Debian 17.12-1.pgdg13+1), pg 1.7.1,
JSON 3.2.0, Rack 3.2.9, Minitest 6.1.0, Linux x86_64. The local server
ran under the unprivileged nobody user on a private Unix socket, no TCP
listener, disposable scim_lab database. The privileged setup role and
non-owner application login were distinct; only the application login was
used for adapter calls. No external data or credentials.

## Offline provenance

Bootstrap workflow 48484412122 / artifact 16371613724. All five exported
file SHA256 checks passed. Image digest:

    postgres@sha256:97fb53376be3e4fb1a8a61421daa69dcc3bf2fa39bda3259f5245f9a455af1a9

Root filesystem archive SHA256:

    ab7f44355810a12394f88d31d945e16e5ae6af7663e6321b0ffe4e52f91306ea

pg gem archive SHA256:

    38fb454ea0858eb76585c93807bfc4c7660d8edca7f098cdb422368511ba5c2f

The PostgreSQL executables ran using compatible local Debian libraries; pg
installed offline into an isolated GEM_HOME. Artifact hashes establish
transfer integrity, not an independent upstream signature verification.
Server stopped after the experiment. Git blob hashes of evaluated code:

    schema.sql         52b53e74a36c2a559964dbb9de0c2c7b9aa5c0ea
    adapter.rb         741f21a62f4a84aa3e55e41d1519ddb3a3c6d91e
    acceptance_test.rb 137701dbe60dea3d6aa59fa33f4dde957c4ac136
    benchmark.rb       568eab2b5e4e14aa722ce0b3e5f5b7274fba0dee

## Acceptance

Initial local run: 5 tests, 48 assertions, zero failures/errors/skips.
Ten additional runs with seeds 1-10: 50 tests, 480 assertions, zero
failures/errors/skips. Tests cover colliding IDs across three scopes,
nonprivileged role and unset RLS scope, direct forbidden cross-tenant
insert, Unicode case-folded lookup, count-only and paged results,
foreign-membership rejection both through HTTP and direct SQL FK,
user-delete cascade, invalid PATCH atomicity, injected SQL trigger failure
after group write, concurrent duplicate creation (201/409) and concurrent
membership additions (both retained). Repeated starts are not exhaustive
interleaving verification. Host core/Rack regression: 147 tests / 26460
assertions passed. No production library files changed in this batch.

Independent service run 48484366290 (commit 11a677b), artifact 16370954903:
5 tests / 48 assertions passed. Its original benchmark used a runner-installed
benchmark gem and the lower middle sample; local final benchmark uses Ruby's
monotonic clock, the average of the two middle samples, and needs no extra gem.

## Local performance observations (milliseconds)

30 measured sequential calls per cell, 3 warmups, a fresh connection per
call, warm synthetic database, single tenant/directory, no HTTP network.
Timing includes result assertions, excludes seeding and ANALYZE.

| Rows | Indexed lookup median/p95 | Count only median/p95 | First 100 median/p95 |
| ---: | ---: | ---: | ---: |
| 1,000 | 2.811 / 5.119 | 2.794 / 3.380 | 3.183 / 3.763 |
| 10,000 | 2.796 / 3.382 | 3.644 / 4.737 | 4.206 / 26.353 |
| 100,000 | 2.788 / 3.410 | 14.704 / 18.487 | 14.695 / 18.033 |

On the 100k dataset, EXPLAIN (ANALYZE, BUFFERS) under the application role
confirmed Index Scan using users_tenant_directory_name_key_key, with the
composite tenant, directory and name_key index condition. One row; planning
0.336 ms, execution 0.062 ms, 7 shared buffer hits for the page query alone.
Not the full adapter call or count timing. The count operation scales with
the matching set; do not call it constant time. The 10k first-page p95 outlier
is retained, not removed. No throughput or production SLA inferred.

## Remaining coverage

Core Users and direct Groups only. No real Okta/Entra tenant, extensions,
production connection pool, ActiveRecord integration, production RLS role
management, global root-search snapshot, stress workload, long-name index
limits or large membership benchmark. The database role can set its scope
and must remain trusted. Full application/production isolation is not proven.
