# External review synthesis - 2026-12-15

Reviewed snapshot: Scimable `29353e07718a34ac7ff0ebc68ab1d9a719a5fc88` (R6 E1/E3/E5 merged). CRMable reference: `9847cec013054fc81f6aa60c4c3a4a2f2d905aff`. Source: two user-supplied review reports and subsequent corrections in discussion on 2026-12-15. This is a paraphrased disposition record, not verbatim reviewer publication, independent audit or approval. Preserve the original reports separately; do not assume earlier findings describe later commits.

## Observations and disposition

| Finding | Verified status at reviewed snapshot | Disposition |
|---|---|---|
| Single gem / Rack-first, dual Rails modes, formal and empirical checks | One required runtime gem (json ~> 3.2); Rails and Rack optional; dedicated and embedded exist | Keep one gem; audit boundaries and public API. Formal models prove bounded properties, not all deployed behavior. |
| Outbox and audit absent from core | Enterprise::MutationJournal already accepts audit/outbox callables; CRMable has durable transactional outbox, journal and reconciliation | Improve installable Rails reference and DX, not a second event abstraction. |
| Storage/PATCH files too large | Distinct persistence and protocol concerns in large files | Extract tested seams before universal mapping. |
| Rails model DSL | Existing Scimable::Model is opt-in declaration, backed by EmbeddedMapping, single declaration per class | Separate mapping object first; mixin optional sugar; mount-bound multiple projections and scoped reference resolver required. |
| PATCH active removal / independent filter / discovery | Known independent active-removal failure and incomplete generic filter evidence; conservative flags deliberate | Alpha protocol gate; no advertising solely from implementation. |
| Ruby compatibility | Reviewer reports 280 core tests on 3.3.6 with Prism dependency adjustment; Rails/3.4 not tested by reviewer | Reproduce frozen, exact environment matrix before alpha. Current supported >=4.0 remains until decision. No silent changes to locks. |
| Credential tasks, Basic, rotation | OpaqueCredentials verifies fingerprints, durable expiry/revocation; records can overlap; no issuance/store/task workflow | Shared lifecycle design RFC 0041, minimal bearer tasks alpha, later explicit strategies and rotation. |
| Entra Gallery | Current verifier consumes access JWTs, no issuer or token endpoint | Token issuance / federation trust are separate from inbound JWT verification; Gallery app-specific acceptance. |
| Custom resources | Dedicated JSON-document bounded filters; no generic column mapping, embedded, scoped arbitrary references or full Bulk/cursor/ETag | After extraction; preserve bounded document backend. |
| User roles/entitlements, Group externalId, expanded mutability | Bounded implementation; no implicit authority from attributes | Explicit roadmap; source-aware access remains host-owned. |
| Rate limits and mass deprovisioning | Process-local budget, attempt-count guard | Atomic distributed budgets; count AND ratio with minimum population and host last-admin policy. |
| Onboarding / host helpers / migration | Existing generators and rich docs, not yet simple supported end-to-end workflow | Alpha quickstart and doctor task, later testing helpers / migration guide. |
| Security and release | Engineering CI and advisory evidence available; independent audit and live provider gates not complete | Propose explicit non-production alpha cutline; owner must approve revised release policy. No automatic gate downgrade. |

## External requirements checked 2026-12-15

Microsoft's Gallery policy allows client-credential OAuth or workload federation, not SCIM Basic or static bearer for new Gallery submissions. Separate validation-only long-lived token allowance. Gallery also requires 25 requests/sec per tenant, non-gallery provisioning/auth validation and discovery; ISV adoption criterion lists 100 mutual non-gallery customers. This is an application onboarding target, not a gem certification. See [Gallery requirements](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/app-gallery-user-provisioning-requirements), [validation](https://learn.microsoft.com/en-us/entra/identity/enterprise-apps/validate-user-provisioning-app-gallery), and [Microsoft WIF reference](https://github.com/AzureAD/SCIMReferenceCode/blob/master/Workload-Identity-Federation-for-SCIM-Provisioning.md).

Related: [R7 roadmap](../roadmap/r7-review-driven-improvements.md), [RFC 0041](../rfc/0041-credential-lifecycle-and-token-issuance.md).
