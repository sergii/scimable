# RFC 0001: Project scope

Status: Proposed

## Motivation

Enterprise directory provisioning is distinct from authentication, OAuth authorization and application-specific access policy. Evaluate whether a Ruby library can make safe integration easier without replacing established identity infrastructure.

## Scope

- Evaluate reusable provisioning primitives and integration contracts.
- Prefer an existing SCIM 2.0 protocol implementation over a new parser or server.
- Validate interoperability with real directory providers before claiming compatibility.
- Keep the host application responsible for authorization and business lifecycle decisions.

## Non-goals

- A new identity provider, authentication system or OAuth server.
- A mandatory database schema, ORM model layout or application-specific workflow.
- Production endpoints, compatibility claims or package publication in the initial PR.

## Milestones

1. Gem bootstrap, unit tests, CI and decision records.
2. Compare protocol libraries in an isolated synthetic application; verify supported Ruby/Rails versions, licensing, maintenance and extension seams.
3. Design authenticated scope resolution, lifecycle contract and error semantics with threat model and negative tests.
4. Implement minimum user provisioning against synthetic fixtures; verify Microsoft Entra interoperability.
5. Evaluate groups, role mapping, Okta and reconciliation.
6. Review release readiness, licensing, package-name availability, security policy and independent application adoption.

## Open questions

Protocol adapter selection, persistence contract, Rails support matrix, credentials, package license, and interoperability evidence are intentionally unresolved. No host application design or private implementation should appear in this repository.
