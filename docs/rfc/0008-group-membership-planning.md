# RFC 0008: Scoped group membership planning

Status: Proposed

Introduce a dependency-free, protocol-neutral change planner before exposing Groups HTTP routes. A trusted host adapter provides an authenticated Scope, the current scoped membership snapshot and a resolver that confirms eligible user references within the same tenant and directory. The resolver must return true explicitly; a missing or out-of-scope reference produces the same generic error.

Support incremental addition and removal or full replacement, including an empty replacement. Duplicate identifiers are normalized to sets without changing their string values. Simultaneous add/remove of the same identifier and mixing replacement with incremental changes are rejected as ambiguous. Incremental additions and all replacement targets require resolution; removing existing stale references does not. Repeating a valid change is idempotent at the membership-set level.

Return a frozen plan containing the desired member IDs, added IDs and removed IDs. The planner never mutates its input or writes to storage. A failed resolution cannot return a partially applied plan. The host must authorize the group operation, read the scoped snapshot, resolve references and apply the plan in an appropriate transaction, enforcing persistence isolation and concurrency control. A plan alone does not prove transactionality or authenticate its scope.

Initial scope: direct user references only. Nested groups, role mappings, HTTP PATCH parsing, group discovery, resource CRUD, real credentials, persisted transactions and provider interoperability remain future work. No application schema or storage choices are introduced.

Local precommit verification: Ruby 3.3.8, seven tests, 51 assertions, no failures/errors/skips. Target Ruby 4.0.10 and Rails 8.1.4.1 verification remains CI-only; no legacy version is added to the matrix.
