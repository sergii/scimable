# ADR 0017: Trusted integration context

Status: Proposed; existing authentication contract remains unchanged.

Authentication derives an immutable tenant and directory scope and opaque actor reference from a host-verified credential. The future integration context additionally binds a configured compatibility profile and, where appropriate, credential identifier. It never contains the credential itself.

The host verifies expiry, revocation and issuer/audience/signature/claim constraints as applicable, then resolves an authorized local directory binding. A JWT claim, URL slug, subdomain, request body, or header is not authorization evidence. If a host uses a routed tenant or directory, require exact agreement with the authenticated scope before dispatch, including discovery and root search. Reject missing or ambiguous binding; choose a non-disclosing 403/404 policy consistently. Do not trust proxy headers unless the host establishes their provenance.

Preserve explicit per-resource authorization; authentication alone never grants access. Do not cache permission decisions across requests. A root search must not combine results from different scopes or profiles. Credentials and context must not be shared through mutable process-global state.

Acceptance: credential rotation/revocation, colliding IDs in different tenants AND directories, routed-scope mismatch without adapter calls, missing/invalid token, spoofed headers, discovery/root search, and real provider integration. Existing AuthenticatedPrincipal and Scope provide the foundation; no new context API is declared stable here.
