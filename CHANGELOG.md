# Changelog

## Unreleased (0.0.1.alpha1 candidate)

No public release has been made by this work.

- Storage-neutral scope, authentication, provisioning and group change contracts.
- Reusable group adapter tests and versioned provisioning event vocabulary.
- Explicit Rails Users, Groups and Discovery mounting with bounded normalization.
- Opt-in external identifiers, profiles, Enterprise attributes and direct User.groups projection.
- Simulated Entra and Okta profiles and installed-gem acceptance tests.
- Rails integration documentation, MIT license and package metadata.
- Reject invalid mounted Group attributes before host policy or adapter dispatch; reject invalid Group snapshots instead of returning success.

- Normalize Entra-style `active` strings in PATCH only and support bounded email-type filtered replacement. Independent mock-idp v0.1.0 checks pass for both Okta and Entra.

- Shared bounded attribute projection on mounted User and Group responses. Independent scim2-tester projection checks for Users pass.

- Bounded POST SearchRequest at resource endpoints and the SCIM root; combined root pagination requires discovery and each selected resource list authorization.

- Accept a matching redundant Enterprise schema marker in whole-extension PATCH values; reject removal of required Group displayName with `mutability`.

- Preserve administrative status on PUT when `active` is omitted; hosts must use the normalized replacement contract. Explicit opt-in unassigned status supports PATCH remove and null without defaulting to true. Generic PATCH discovery remains conservative.

- Reject malformed UTF-8 JSON bytes, including binary-tagged Rack input, before protocol normalization.

- Canonical `Scimable::Rack` transport with Rails namespace and require-path aliases.
- Declare JSON `~> 3.2` as the only runtime dependency, retaining Ruby 4.0 as the minimum. Standalone Rack contract tests run in the default suite.

Real provider acceptance, production database behavior, broader protocol
conformance and final security review remain open.

### Adapter contract changes (unreleased)

- Mounted list operations now require a validated `ListQuery` and a `ListResult`
  containing the filtered total and the requested page. No full-array fallback.
- Root search counts selected resource types and fetches bounded pages only.
- Rack dispatch reuses a principal-aware `Provisioning` instance. The existing
  scope-resolver entry point remains available for direct core integrations.

- Mounted User adapters now use native symbol keys, including nested profile and Enterprise attributes and PATCH operation keys. Wire paths and verbs remain strings.
- Optional structured `on_error` callbacks report unexpected endpoint failures without forwarding Rack request data.
