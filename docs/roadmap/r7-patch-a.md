# R7 Patch A - first bounded implementation increment

Status: candidate, not alpha-ready. Based on proposed RFC 0041. This increment deliberately does not change the existing release policy.

- A1: add a separate generic installed-gem optional-active external witness; retain boolean-required Rails/default host behavior. Missing active must not authorize access. A nullable Rails migration and host authorization proof remain open.
- A2: add first-party external HTTP cross-tenant and same-tenant cross-directory filter witnesses, preserving independent checker outcomes. The independent checker has historically not issued filter requests; these new probes are not independent filter acceptance. Discovery flags remain conservative.
- A3: experimental host-owned static bearer enrollment seam over OpaqueCredentials, generated secret, fingerprint, explicit operator policy, expiry, scoped revocation callback and overlap. Persistence/audit transactions and client status remain host-owned; no generated durable credential store or CLI yet. Do not deploy the seam without a verified adapter.
- A4: credential CLI and full quickstart remain dependent on durable scoped repository and fresh application acceptance.
- A5: add doctor Rake task backed by the same storage check as the generator, tested in fresh Rails, including wrong-mode rejection. Doctor does not attest credential/production security.
- A6: run disposable Ruby compatibility probes with explicit temporary gemspec requirement override on 3.3/3.4 only; committed gemspec and locks stay unchanged. Record dependency/runtime failures, not support promises.

No OAuth endpoint, WIF, Basic, live provider, deployment or publishing changes. Follow-up: durable credential repository with migrations and real concurrency/rollback tests; create/revoke CLI; quickstart; choose active-removal policy for Rails after host authorization evidence; obtain independent filter coverage before enabling discovery.

## A.2 candidate

Adds opt-in dedicated Rails credential tables, scoped client/credential and metadata audit records, primary-state lookup, explicit enrollment/revocation tasks and an integration guide. The generated store is a bounded experimental reference, not universal authentication storage. Existing installs are unchanged until the separate generator and migration run. Fix doctor task by explicitly loading routes before reading the built configuration. Test both databases, rollback, invalid bindings and fresh installed CLI; real provider acceptance and independent filter evidence remain open.
