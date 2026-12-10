# RFC 0021: Extract bounded protocol helpers

Status: local draft; not a production mount or a stable public API.

## Decision

Move the already exercised group wire mapping, User profile attributes, and Enterprise User extension normalization into `lib/scimable/protocol/`. Load them explicitly with `require "scimable/protocol"`. Do not load Rails, Scimitar, Minitest, storage or CRMable from the protocol entrypoint. JSON is supplied by the target Ruby 4.0 runtime (default gem). The normal core entrypoint remains unchanged.

A transport-neutral `WireError` carries a safe fixed detail and `scim_type`. The reference Rails controllers translate it into a SCIM 400 response. Existing fixture names alias the packaged implementations, rather than maintaining copies of the wire code. The original standalone Users and probe tests remain regression gates.

## Draft usage

```ruby
require "scimable"
require "scimable/protocol"

wire = Scimable::Protocol::GroupWire
payload = wire.replacement(wire.decode(raw_json), external_ids: true)
# Dispatch through the authenticated, authorized host gateway.
```

`GroupWire.resource` accepts a trusted collection path for rendering resource locations. It does not determine authentication, resource ownership or canonical host URLs. `UserProfileAttributes.apply` and `EnterpriseUserAttributes.apply` mutate a caller-owned working snapshot; callers must discard it on failure and validate references inside the host transaction. They do not load models, query storage or perform HTTP requests. Enterprise manager reference rendering currently assumes `/scim/v2/Users`; custom mounting and canonical identifier encoding remain to be designed. Local matching and uniqueness policies, cross-resource deletion, audit persistence and external identity storage remain host responsibilities.

## Acceptance and limits

Run the existing Groups and Unified HTTP tests against the packaged helpers, standalone Users and other existing suites, plus direct protocol tests under the core bundle. Build and install the gem privately, then load its protocol entrypoint from a different directory without Rails or the source tree on the load path. No new gemspec dependencies, existing HTTP routes, production controller, engine, real provider acceptance, CI changes or remote writes in this increment. This is the first extraction slice, not a production adapter. User CRUD orchestration, full filter/PATCH grammar, discovery integration and host-supplied route/authentication wiring remain open. No claim of full RFC conformance.
