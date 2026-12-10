# ADR 0017: Trusted integration context

Status: Proposed; existing authentication contract remains unchanged.

Authentication derives an immutable tenant and directory scope and opaque actor reference from a host-verified credential. The future integration context additionally binds a configured compatibility profile and, where appropriate, credential identifier. It never contains the credential itself.

The host verifies expiry, revocation and issuer/audience/signature/claim constraints as applicable, then resolves an authorized local directory binding. A JWT claim, URL slug, subdomain, request body, or header is not authorization evidence. If a host uses a routed tenant or directory, require exact agreement with the authenticated scope before dispatch, including discovery and root search. Reject missing or ambiguous binding; choose a non-disclosing 403/404 policy consistently. Do not trust proxy headers unless the host establishes their provenance.

Preserve explicit per-resource authorization; authentication alone never grants access. Do not cache permission decisions across requests. A root search must not combine results from different scopes or profiles. Credentials and context must not be shared through mutable process-global state.

Acceptance: credential rotation/revocation, colliding IDs in different tenants AND directories, routed-scope mismatch without adapter calls, missing/invalid token, spoofed headers, discovery/root search, and real provider integration. Existing AuthenticatedPrincipal and Scope provide the foundation; no new context API is declared stable here.

## v3 clarification: access-token verification and directory binding

A host implementing JWT access-token verification must use an explicit trusted issuer configuration and algorithm allowlist, trusted issuer JWKS with bounded refresh and key rotation, signature validation, audience and expiration checks, not-before validation when present or required, and the required permissions. For RFC 9068 tokens, validate the access-token type and profile-specific required claims; never accept OIDC ID tokens as access tokens. Do not fetch keys from arbitrary token-supplied URLs. Match the verified issuer and configured client/subject identity (and provider-specific tenant claim when required) to exactly one enabled local directory binding. Do not treat sub and client_id as interchangeable or require tid for every issuer. A verified token does not by itself authorize SCIM. Reject ambiguous, disabled or unbound identities; verify credential revocation and authorization separately. Opaque bearer credentials remain supported. These requirements constrain optional host integrations; the core does not implement an OAuth authorization server.

References: [RFC 8725 §3](https://www.rfc-editor.org/rfc/rfc8725.html#section-3), [RFC 9068 §2.2 and §4](https://www.rfc-editor.org/rfc/rfc9068.html#section-4), [RFC 7644 §6](https://www.rfc-editor.org/rfc/rfc7644.html#section-6).

## First runtime increment: static mount binding

`Authentication#bound_to(scope)` returns a verifier restricted to an exact tenant/directory pair. Authentication runs first; a valid principal from another scope raises Forbidden without adapter dispatch. A bound verifier does not cache credentials and cannot relax an existing binding. `Rack::Application.new(route_scope: scope, ...)` applies the restriction to Users, Groups, discovery and root search. The host must configure the correct mount binding; this does not infer a scope from a URL, header or body. Dynamic routed-scope resolution and profile selection remain future work. No new persistence isolation or JWT verification is implied.

The existing immutable AuthenticatedPrincipal is extended with the credential-attested compatibility_profile rather than introducing a second overlapping context object. It retains the existing scope/actor contract. The host remains responsible for consistently loading profile configuration from the authenticated directory. Root search refuses a changed profile as well as a changed scope or actor.
