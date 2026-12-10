# SCIM One v2: design follow-up

SCIM One is an imagined reference product, not a released competitor or a verified implementation. Its revised concept converges with Scimable's storage-neutral core and host boundaries. Adopt the security requirements without rewriting the existing core or making Rails mandatory.

Adopt: credential-bound directory profiles, scoped references and database defense in depth, explicit route matching, metadata-only audit, distinct concurrency and retry semantics, gate-based releases, native SCIM schema resources and standards-based cursor pagination. Add optional batch loading and SQL query-count assertions in Rails integration.

Qualify: RLS is not universal isolation; verified domain/email is not sufficient account linking authority; unique constraints are not response replay; postcommit enqueue is not a transactional outbox; opaque cursors need appropriate protection but need not use a prescribed encryption format. RFC 7644 Bulk permits dependency-aware processing and partial success. Cursor support is an optional GA capability, not a universal live provider requirement. Do not label simulations as certification.

Preserve five delivery batches; defer Bulk, long-tail providers, SCIM Events, Device Schema research, Inspector and outbound client until after GA. See ADRs 0017-0021 and release gates. No runtime behavior is changed by this document.
