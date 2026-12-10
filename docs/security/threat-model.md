# SCIM security threat model

Status: Proposed baseline for Batch 1. No external audit or security certification.

## Assets and trust boundaries

Protect credentials, tenant and directory bindings, user/group identities, membership references, provisioning availability and audit integrity. IdP requests, URLs, headers, payloads, resource identifiers and cursors are untrusted. Credential verification, authorization, adapter code, database configuration and audit consumers are trusted host components whose actual behavior requires verification. A compromised host or database administrator is outside the library's isolation guarantee.

## Control policy

Fail closed, authenticate before deriving scope, authorize before dispatch, and never infer permissions from provisioned identity fields. Scope all reads, writes and references to both tenant and directory. Use defense in depth in persistence. Reject untrusted profile selection and automatic account linking. Bound input and query complexity; sanitize responses and operational metadata. A successful response requires verified commit semantics in the production host. Delivery of a response or asynchronous effect is not guaranteed merely by commit.

## Evidence and gates

The companion [threat catalog](threats.yml) links threats to existing source-level or reference evidence and names missing acceptance gates. Existing tests do not prove arbitrary host behavior. The formal model catalog at [formal/invariants.yml](../../formal/invariants.yml) remains the source of bounded model/replay results; do not promote these to universal proofs. Negative cases must exercise both cross-tenant and cross-directory access. Provider emulators do not substitute for live acceptance.

Release gates are recorded in [release-gates.yml](../roadmap/release-gates.yml). Track exact commit, environment, test outcome and limitations when closing a gate. Review private disclosure, dependency advisories, token lifecycle and host logging before production exposure.
