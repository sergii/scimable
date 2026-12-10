# RFC 0032: Bounded POST SearchRequest

Status: local alpha candidate, not published.

RFC 7644 sections 3.4.2.3 and 3.4.3 describe search across resource types and POST search requests. See https://www.rfc-editor.org/rfc/rfc7644.html#section-3.4.3.

## Decision

Support `POST /Users/.search`, `POST /Groups/.search` and `POST /.search` under the configured SCIM root. Accept the SearchRequest schema, JSON integer pagination, arrays of projection paths and bounded filter strings. Reject unknown fields, conflicting projections, nonempty URL query parameters, invalid types, excessive input and unsupported sorting. The body is not a mutation payload; resource searches reuse the ordinary `:list` provisioning operation, policy, scoped adapter and bounded GET filters. No new runtime dependency or persistence contract.

Root search uses the existing Discovery mount. The discovery policy must explicitly allow the principal. Each selected resource authenticates the same credential, requires matching tenant/directory/actor identity and applies its own `:list` authorization. No partial results are returned if any selected resource fails authorization or validation. Only configured resources are included. The root filter is limited to a single `meta.resourceType eq "User"` or `meta.resourceType eq "Group"` expression, or no filter; other expressions fail with `invalidFilter`. No generic cross-resource query grammar is claimed. The root paginates the combined projected result (Users first, then Groups, each in host order), max 100 per page. It materializes scoped lists in memory; this is not a streaming or database-optimized implementation. It does not guarantee a consistent snapshot across separate resource adapters, and authorization of a list does not imply the right to mutate resources.

Projection uses the existing public snapshot rules, including mandatory `id` and `schemas`. Neither discovery nor the resource policy alone can authorize a root search. Discovery continues to advertise general PATCH and filter support as false.

## Verification

Core and mounted regression tests cover normalization, GET/POST equality, read-only credential behavior, cross-tenant/directory isolation, mixed-resource projection and pagination, root filter restriction, malformed input, policy denial and mismatched authenticated principals. The unmodified scim2-tester 0.6.6 yields 142 passed, 7 failed, 8 skipped (157 results). The previous two User search errors become 30 successful checks; the denominator therefore changes from 129. All seven remaining errors concern synthetic Group fixtures referencing nonexistent users (six creation failures, one replacement failure). Do not relax integrity checks or count these as passes. Generic PATCH is still not evaluated by that tester because discovery advertises false. Independent SSOJet mock-idp profiles pass 24/24 each. No cloud-provider or production-persistence certification is claimed.

No remote changes, commits, publication or new dependencies.
