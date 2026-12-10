# RFC 0005: Users HTTP experiment

Status: Proposed

## Goal

Exercise the Scimitar resource-controller boundary through Rails HTTP integration tests, using the protocol-neutral authenticated dispatcher and synthetic storage.

## Scope

GET /scim/v2/Users, GET /scim/v2/Users/:id and POST /scim/v2/Users. Scimitar handles the request/response controller machinery and resource parsing. The fixture implements only userName, active, generated opaque identifiers and basic resource metadata. Static fixture tokens are test data, never deployment credentials. The test file refuses to boot outside RAILS_ENV=test.

Tests cover missing/invalid credentials, valid but denied operations, scoped listing and lookup, duplicate userName within one scope, and basic pagination. Unsupported filtering returns an explicit error. Discovery, projection, filtering, PUT, PATCH, DELETE, Groups, persistent concurrency, transactionality, token rotation and provider compatibility are outside this experiment.

## Acceptance

Run the HTTP integration suite under the pinned Scimitar/Rails dependencies. A green suite establishes only the tested synthetic behavior. It is not certification, a production API or a completed Users implementation. No runtime dependency, host schema, public adapter API or publication decision is introduced.

## Next

Resolve filtering and advertised capability semantics, then add mutation and deprovisioning experiments before selecting the production adapter boundary.

## References

- https://www.rubydoc.info/gems/scimitar/Scimitar/ResourcesController
- https://github.com/pond/scimitar
- https://www.rfc-editor.org/rfc/rfc7644
