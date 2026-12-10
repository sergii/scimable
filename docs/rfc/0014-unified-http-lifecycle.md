# RFC 0014: Unified Users and Groups HTTP lifecycle

Status: Local experimental draft; no public API or production mount.

Boot a third, test-only Rails application using the existing Users and Groups controllers and transport mapping. Extract the original Users fixture/controller definitions from the standalone test runner and move the Groups authenticator configuration into its standalone runner. Both original suites continue to run separately with their original routes, tests and authorization semantics. The unified app configures a single host credential verifier for both resource types and uses the original Users credential scopes. In this app, the read-only credential belongs to a distinct fixture scope, not the standalone Groups scope. The verified principal is passed internally to the dispatcher; the host owns credential verification and authorization. No new Scimable runtime feature or dependency is introduced.

## Lifecycle semantics and transaction boundary

- Groups resolve direct User references against the same scoped registry written by the Users endpoints; the existence of an inactive identity still permits directory membership. This is not application access.
- Deactivation and reactivation preserve directory membership. The host decides session/access consequences separately.
- DELETE User removes that directory resource and its memberships from all groups in the same scope. DELETE Group leaves users intact. Recreating a username generates a new ID and does not inherit previous memberships. The fixture uses generated UUIDs; a forced collision/reuse guarantee is not established here.
- The synthetic host serializes gateway operations with a Monitor and restores snapshots of both indexes and retired-user state if any operation fails. Group cleanup is internal referential maintenance, authorized as part of the User deletion, not a separately granted external Group PATCH permission. A test injects failure after the second group write to check rollback across both resources. No database transaction, production concurrency, or crash durability claim follows from this test.

## Verification and limits

Run `RAILS_ENV=test bundle exec ruby -Ilib experiments/scimitar/unified_http_test.rb` in a separate process. The unified suite verifies dynamically created references, cross-tenant and cross-directory rejection, activation, removal, rollback, shared authentication and authorization, and recreation without inherited memberships. Run both original standalone suites as regression checks. Keep all storage and lifecycle orchestration in the host fixture, not the gem. Do not add Group discovery claims yet: discovery is a separate next step. User `groups` backreferences, complete RFC 7643/7644 support (including filtering, projection, absolute resource locations and PATCH edge cases), real Entra/Okta integration, real persistence and access revocation remain unverified. This draft does not change remote code, CI, or the public API.
