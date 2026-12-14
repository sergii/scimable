# R6.1 - Capability discovery

Status: bounded diagnostic increment merged; general advertisement remains deferred.
Baseline: 7aa46f48fb69e9bbaebb8a9bd05aebcec6b9a185.

## Scope and observed boundary

The previous Capability object exposed equality and generic adapter lists but did not distinguish enabled scale per resource from aggregate advertised flags or actual Bulk mounting. Add detached trusted-host feature_status diagnostics. Keep standard ServiceProviderConfig unchanged: no proprietary wire fields, no discovery auth changes, no flag promotion based on adapter presence or a green expected-result suite.

| Feature | Current configured behavior | Advertisement decision |
|---|---|---|
| PATCH | bounded native operations; optional schema-aware adapter | false; active removal and arbitrary extension/multivalued persistence remain incomplete |
| Filter | bounded equality, optional mapped generic compiler | false; unsupported paths, root search and independent generic filter coverage remain incomplete |
| Bulk | optional explicit route with transactional endpoints | false; experimental bounded cycles/operations, incomplete independent acceptance |
| ETag | opt-in versioned resource endpoint | true only when all resources configured |
| Sort | opt-in mapped sorting | true only when all resources configured |
| Cursor | opt-in forward traversal | true only when all resources configured; shortest configured TTL |
| Change password | not implemented | false |

Diagnostic metadata is not a principal-specific authorization result or independent verification. The report includes :not_attested rather than inventing a runtime evidence level. It does not contain credentials, user data, adapter objects, or policy results. Standalone discovery does not infer a Bulk route; unified Application derives the marker from its constructed Bulk endpoint. The marker never enables a route.

## Acceptance

- Unit: mixed/single-resource feature flags, TTL aggregation, invalid Bulk marker, detached diagnostic mutation, generic adapter configuration not promoting general flags.
- HTTP: real Batch 5 Rails storage on SQLite and PostgreSQL, compare mounted feature status to ServiceProviderConfig, execute bounded PATCH/filter and configured Bulk despite conservative flags. Existing scale acceptance covers conditional writes, sort, cursor and negative scope/expiry. Full CI and independent expected-results suite must pass unchanged.
- Preserve current API and wire flags; no release gate promotion.
- Deferred: truthful broader general support only after R6.7-10 mapping, protocol and independent interoperability coverage. This batch does not claim discovery-driven clients can discover all bounded operations.

When PR checks pass, record exact run evidence and close this bounded diagnostic increment; remaining interoperability gaps stay explicit. Do not confuse R6.1 completion with full general PATCH/filter capability.

## Verified checkpoint

PR #30 merged at 96aa1662f635d437300fd448cda047d41945c975, all 16 checks passed. Full CI 49402880897, comparison 49402880794, extended comparison 49402880559, fresh Rails 49402880543, rehearsal 49402880555 and audit 49402880367. This is configuration diagnostics and bounded acceptance, not general PATCH/filter/Bulk conformance.
