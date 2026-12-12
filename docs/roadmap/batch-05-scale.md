# Batch 5: Scale & Ecosystem

Baseline: merged Batch 4 `e5d111c16fe9112213ee036bf037a360588b270f`, tree `6af4e52218739bfc06881944d9d3291f8950245d`.
The bounded local implementation is not GA, RFC certification, a production load test, or a release authorization.

| ID | Acceptance boundary | Evidence / remaining limitation |
|---|---|---|
| AC01 | Representation ETags and atomic conditional writes | Scoped Rails transaction on both DBs; concurrent PostgreSQL writes produce 200/412; requires read and mutation authorization |
| AC02 | Deterministic sorting | Mapped id and primary label; case-folded label, id tie-break; GET and resource POST search; not arbitrary attributes/root search |
| AC03 | Cursor pagination | Encrypted, scope/principal/query-bound forward keyset by id; GET/POST, count zero, expiry, tampering, no snapshot or reverse traversal; bounded RFC 9865 profile |
| AC04 | Bulk partial outcomes | Opt-in `/Bulk`, separate policy, at most 20 operations and 128 KiB, per-operation unit of work, failOnErrors; full RFC interoperability not established |
| AC05 | Bulk dependencies and cycles | Supported canonical member/manager references and resource paths; forward resolution, duplicate/missing checks; opt-in two-phase manager cycles (including self cycles) in an atomic strongly connected component, full create and PATCH policy checks, final ETags, rollback. Other schema cycles remain unsupported, not universal RFC conformance. |
| AC06 | Large groups | Existing 1,000 member limit, 10,000 total page membership cap, one bounded membership SELECT; no unlimited groups |
| AC07 | Performance/concurrency | Disposable 10-group/10,000-membership page benchmark (20 samples after 3 warmups), concurrent conditional write and existing concurrency scenarios; no production SLA |
| AC08 | SCIM Inspector | Offline allowlisted envelope metadata and repository CLI; no hosted UI or traffic recorder |
| AC09 | Safe replay | Synthetic dry-run retained; explicit production original enrollment and replay-only lookup, durable scoped unique ledger, encrypted exact successful response, fresh policy, atomic resource/journal/receipt commit, concurrency and failure tests on SQLite/PostgreSQL. Unenrolled historical requests cannot be safely re-executed; unsupported routes and failed/unrecorded outcomes are not replayed. |
| AC10 | Outbound provisioning contract | Immutable scope-bound commands, trusted host transport, classified outcomes and no automatic retry; no HTTP client or remote provisioning certification |
| AC11 | Standards and migration policy | Updated capability inventory and RFC registry, documented opt-in and compatibility boundaries |
| AC12 | Regression, package, checkpoint | Local regression, both real databases, isolated installation, exact patch replay; external/production gates remain open |

## Standards scope

- RFC 7644 sections 3.4.2.3 (sort), 3.7 (Bulk) and 3.14 (versions): https://www.rfc-editor.org/rfc/rfc7644
- RFC 9865 (October 2025), cursor query/response, error and discovery requirements: https://www.rfc-editor.org/rfc/rfc9865 . This implementation retains index pagination as default and provides bounded forward cursor pagination only on Users/Groups. Cursor + sorting or startIndex is rejected. No reverse cursor or snapshot isolation across pages. The host must reauthorize each page. Root .search does not implement cursor/sort.
- RFC 9944 device schemas and RFC 9967 SCIM Security Event Tokens remain research, not implemented or advertised: https://www.rfc-editor.org/info/rfc9944/ and https://www.rfc-editor.org/info/rfc9967/ .

## Version and API policy

Current alpha package version and dependencies are unchanged. Existing mount configurations remain default-off for new ETags, sorting, cursor and Bulk features. Explicit new flags select the new trusted adapter contracts. Unsupported conditional headers now fail closed instead of being silently ignored. Existing ListQuery, FilterListQuery and ListResult constructors retain previous default behavior; custom opt-in storage must implement the new sort/cursor fields and return `more:` for cursor pages. Neither the old adapter nor static capability flags can establish database atomicity; custom storage owns that contract. The opt-in Rails storage still requires the same shared directory-lock discipline from every writer. New page membership caps can reject previously returned very large pages; reduce count rather than silently truncating. No destructive migration is required. Production replay opt-in needs a dedicated ledger table on the same database pool. Roll back by disabling options and using the previous release code. A host must test its own policy and adapter before enabling new features. The gem is not yet published; no stable 1.x API guarantee or production migration SLA is implied. Public API changes, schema migrations, release notes and provider validation must be reviewed before any GA tag.

## Reproduction

Use the same verified offline dependencies and disposable database environments as Batch 4. `script/test-batch5` runs the existing implementation regression and new source/installed suites. `experiments/batch5/benchmark.rb` is an isolated measurement runner, not a fixed latency gate. Run with `SCIMABLE_BATCH3_DATABASE_URL` pointing to an empty disposable PostgreSQL database, or unset it for SQLite. Prior formal and SDK evidence remains scoped to the Batch 4 model/SDK; these are not new proofs for Batch 5. Independent provider acceptance and circular references outside the supported schema set remain open. Production replay requires enrollment at original execution, not retroactive idempotency for arbitrary historical traffic. Keep release gates G01-G06 open/partial until their separate criteria are met.
