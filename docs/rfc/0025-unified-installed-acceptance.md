# RFC 0025: Unified installed gem acceptance

Status: locally verified draft (v25). No production deployment or provider certification.

## Boundary

Mount the actual `UsersEndpoint`, `GroupsEndpoint` and `DiscoveryEndpoint` from the installed gem at a common custom root. Use one host credential verifier, resource authorization policy, separate discovery policy and shared scoped identity registry. The host owns storage, transactions, uniqueness and lifecycle semantics. No production gem source changed in this checkpoint.

## Acceptance

`experiments/rails/unified_mount_test.rb` is a separate synthetic Rails application with seven tests covering discovery-to-resource route traversal, Entra-shaped lookup and idempotent membership operations, Okta-shaped PUT and PATCH with echoed IDs, cross-tenant and cross-directory rejection, user deactivation/reactivation and removal, multi-group cleanup rollback, and credential revocation plus independent discovery authorization. No external credentials or network calls are used.

The fixture stages a deep copy of a scope's state under a Monitor, checks references against the staged user registry and publishes only on success. This is deliberately not a database transaction or a production adapter. No session revocation, real authorization policy, audit persistence or permission grants are implied. The fixture retains group membership during deactivation and removes membership on deletion; these are host policy choices. Group externalId is validated by the fixture (optional string, 1024 byte limit); no uniqueness policy is imposed on that identifier.

The first run exposed a mistake in the synthetic member resolver's Ruby keyword argument binding, corrected without changing the library. The installed acceptance uses a fresh private gem installation, a separate host directory with only test files and the necessary synthetic Group Store fixture, and no source-tree load path. All four mount suites are executed in separate Ruby processes. The harness checks that the loaded gem path belongs to the private installation. See checkpoint verification.txt for the recorded results.

## Outstanding

Enterprise extension and reverse User.groups projection are not part of the mounted endpoint. Full SCIM grammar, production persistence and transaction guarantees, real Doorkeeper, Entra and Okta, production error reporting, license and release approval remain open. The next step is bounded Enterprise extension integration, with explicit host reference validation, or defer it explicitly for the first prerelease.
