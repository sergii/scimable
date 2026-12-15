# R7 Patch B - first increment: lifecycle and credentials

Status: candidate; exact baseline df5665f892a052902847ab320cffa8092b83ff4b (PR #37 merged, eight post-merge workflows green).

- B1: implement opt-in unassigned active in both Rails storage modes with explicit nullable/default-free boolean, mandatory guard and true-to-unassigned deprovision checks. Default boolean semantics unchanged. SQL/HTTP acceptance and a reference exact-true authorization witness; actual CRMable reconciliation/production policy remain unverified for this opt-in.
- B4: reject enrollment outside configured directory profiles, bypass query cache during writes, parallel issuance and idempotent revocation tests for SQLite/PostgreSQL. No in-flight cancellation guarantee or independent security audit.
- B2/B3: independent filter acceptance not yet demonstrated; retain conservative discovery.
- B5/B6/B7: quickstart, supported Ruby policy and list/rotation CLI remain separate work. Ruby 3.3/3.4 probes passed in Patch A with a temporary gemspec override, not official support.
- No release, deployment, key rotation or OAuth/WIF behavior.

Preflight must pass against exact candidate before opening a PR. Existing release gates remain unchanged.

## B.2 candidate

B7: bounded authorized metadata listing, one-time static bearer replacement, atomic predecessor expiry shortening, one successful rotation per predecessor via durable audit marker, rollback and concurrent race acceptance. The seven-day grace ceiling is an explicit conservative design choice; never extend an existing credential. No HMAC key rotation. B5: provide a short local-to-Okta managed-credential onboarding guide; live provider verification remains open. B2/B3: independent candidate Go suite (github.com/scim2/test-suite) can force filter checks without changing discovery; review and pin source before execution. The upstream suite is initial draft; no filter conformance claim or discovery promotion until actual HTTP evidence. B6: maintain Ruby >=4.0 pending owner approval; Patch A probes on 3.3.14 and 3.4.13 remain evidence, not support policy.
