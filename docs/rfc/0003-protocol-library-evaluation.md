# RFC 0003: Protocol library evaluation

Status: Proposed
Reviewed: 2026-12-09

## Candidates

| Candidate | Reviewed version | Evidence | Decision |
| --- | --- | --- | --- |
| Scimitar | 2.15.0 | MIT; published 2026-03-05; Ruby >= 2.7; Rails engine, custom authentication, resource controller and optional ActiveRecord layer | Preferred experiment |
| scim-kit | 0.8.1 | Lower-level schema and filter toolkit; more server integration is left to callers | Fallback for protocol primitives |
| devise_scim | 0.4.0 | Rails >= 7, Ruby >= 3.3, Devise >= 4.9; documents multi-tenancy and Doorkeeper | Compare if authentication coupling is acceptable |
| New protocol implementation | N/A | Highest maintenance and interoperability burden | Reject absent demonstrated blocker |

The evidence is documentation review, not a security audit or provider certification. The existence of multi-tenant alternatives means multi-tenancy alone is not a differentiator.

## Experiment

Run an isolated Rails application with Scimitar pinned to 2.15.0. Check the engine boot, core User/Group resource constants, controller inheritance and the storage extension seam. No production route, credentials, persistence schema or private application data. Do not add Scimitar as a runtime dependency yet.

## Further gates before adoption

- Verify custom authenticator fails closed and resolves a scope from verified credentials.
- Exercise actual HTTP requests for discovery, list, create, replace, patch and delete.
- Verify unsupported capabilities are not advertised.
- Verify scoped list/filter, ID lookup, updates and deletion with synthetic independent tenants.
- Verify error semantics, stable identifiers, retries, atomicity and provider-specific behavior.
- Review resolved dependency versions and advisories; run against supported Rails versions.
- Run real directory interoperability checks separately.

Passing the boot probe establishes API availability only. It does not establish HTTP behavior, tenant isolation, or SCIM conformance.

## References

- https://rubygems.org/gems/scimitar/versions/2.15.0
- https://github.com/pond/scimitar
- https://www.rubydoc.info/gems/scimitar/Scimitar/ResourcesController
- https://www.rubydoc.info/gems/scim-kit/frames
- https://www.rubydoc.info/gems/devise_scim
- https://www.rfc-editor.org/rfc/rfc7644
