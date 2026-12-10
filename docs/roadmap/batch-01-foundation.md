# Batch 1: Foundation & Security

Base: `f021cb7758369881a14cc364d496a9314f33ad82`. This is the first increment of the proposed five-batch roadmap, not a release declaration.

| Workstream | Existing evidence / remaining gate |
| --- | --- |
| Architecture and packaging | Rack endpoints and host contracts exist. Add a unified Rack application and ADR. Preserve the existing Rails compatibility alias until an explicit migration is designed. |
| Public contracts | Native snapshots, immutable scope, bounded list query, explicit policy and adapter already exist. Review stability before release. |
| Tenant and directory isolation | Synthetic tests and PostgreSQL RLS reference acceptance exist. Production-like CRMable and actual credential binding remain unverified. |
| Atomicity and retries | PostgreSQL reference tests cover rollback and selected concurrent writes. Host transaction boundary and response serialization failure after commit remain open. |
| Credential lifecycle | Authentication verifier contract exists; real expiry, revocation and directory binding require host acceptance. |
| Supply chain and review | Locked dependencies and artifact hashes exist. Dependency advisory review, release trust and independent security review remain open. |
| Publication | Unpublished alpha. No publishing until documented gates and separate release decision. |

## Current increment

Add a unified Rack application and routing/security regression coverage; establish the proposed Rack-first decision. Full CI must pass before merge. Real provider tests, production storage, and security review are not replaced by synthetic evidence.
