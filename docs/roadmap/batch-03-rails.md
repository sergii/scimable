# Batch 3: Rails & Developer Experience

Baseline: merged Batch 2 `a15f5edbcbf83d46fa632521b8b4a79561511062`, exact tree
`3b9cbe8d87607c37579a36f3529c71a73f7dd0d4`. Scope frozen; no additional sub-batches.

| ID | Fixed acceptance | Local evidence |
|---|---|---|
| AC01 | Optional Engine, unchanged core dependency boundary | Package smoke; mounted application |
| AC02 | Explicit configuration and mount | Rails application; auth and discovery requests |
| AC03 | Resource Adapter DSL | Model mapping and constraint validation |
| AC04 | ActiveRecord User CRUD and lifecycle | SQLite and PostgreSQL HTTP acceptance |
| AC05 | Groups and direct membership synchronization | Both databases; delete cleanup |
| AC06 | Mapped generic Arel filters | Both databases; Batch 2 differential suite |
| AC07 | Atomic PATCH and rollback | Late operation failure, ambient transaction rejection |
| AC08 | Scope and DB constraints | Reused ID, cross-directory FK, unique keys, PostgreSQL concurrent writes |
| AC09 | install/resource/doctor generators | Discoverable generators; migration up/down; repeat install |
| AC10 | Runnable CRMable Rails example | Local Rails boot with mounted Rack and real databases |
| AC11 | Supported version compatibility and local integration | Ruby 4.0.10 / Rails 8.1.4.1, SQLite 3.54.1 / PostgreSQL 17.12 |
| AC12 | Documentation, packaging, regression, checkpoint | `script/test-batch3`; installed gem; exact patch replay |

The local acceptance is for dedicated bounded core directory storage. Live Entra ID
and Okta, wider version matrix, actual CRMable production deployment, RLS for the
new adapter, extension/custom resource storage and external certification are not
established. Keep the general release gates open. No publication.
