# 0039: Public API review before alpha publication

Status: proposed additive R5.4 change, pending CI and maintainer policy review. Baseline: 93f87e8523b1c17cc7318010be93b977d4654d1d.

## Actual architecture

| Responsibility | Current implementation | Alpha decision |
|---|---|---|
| Authentication / tenant identity | Authentication, AuthenticatedPrincipal, Scope | Explicit verifier and trusted scope; no inferred tenant |
| HTTP entry | Rack::Application and resource endpoints | Preserve existing mounted contracts |
| Native protocol schemas | Protocol::BuiltInSchemas, SchemaRegistry, SchemaDefinition | Keep independent of Rails and storage |
| Rails mapping | RailsIntegration::Configuration#resource and Resource | Explicit column/model mapping; retain DSL |
| Persistence | RailsIntegration::Storage and dedicated generated tables | Verified same pool and composite scoped constraints |
| Developer tooling | Install, resource, doctor generators | Keep install non-operational; resource snippets optional |
| Optional enterprise / scale / replay / outbound | Separate opt-in helpers | Experimental; no automatic activation |

The historical Scimable::Rails alias points to Rack, not RailsIntegration. Preserve for alpha compatibility; document the canonical engine require. Do not rename the module or package in this release. Protocol schemas define metadata, resource mappings describe persistence; SchemaDefinition cannot register custom endpoints. There are no required host UserSchema or GroupSchema classes, and there is no model mixin. A custom resource DSL that maps arbitrary existing identity models would require a separate storage and authorization contract, not cosmetic renaming.

## DX finding and decision

The generated conventional tables required two redundant mapping declarations, despite their known columns. Add one named helper, RailsIntegration.dedicated(users:, groups:, **options), delegating to the same configure and resource path. Caller still explicitly supplies all four model classes, authentication and both authorization policies. No constant lookup, hidden policy, implicit scope, route or persistence bypass. The mount and doctor behavior are unchanged. Custom column mappings still use configure/resource. The helper is tested through installed-gem Fresh Rails acceptance and dedicated storage tests in the existing SQLite/PostgreSQL suite. It forwards opt-in scale and verifies missing policies, invalid model mapping and denied access. Existing native fixtures continue to use the explicit path.

Not a new DSL framework: a host is free to organize configuration into its own plain Ruby resource classes later, but a host-class API or schema-to-storage compiler would be an unverified abstraction. Do not duplicate native schema descriptors in every app or imply arbitrary schema registration mounts a resource.

## Public contract boundary

Documented entry points and callable signatures in the integration guide are the intended alpha surface. Storage internals, endpoint private methods, parsing helpers and test fixtures are implementation details; experimental protocol builders and advanced helpers are not a frozen 1.0 API. Keep existing documented signatures during this increment. Require explicit migration notes before incompatible alpha changes; use a deliberate stable contract review before 1.0.

## Acceptance and limitations

- Existing explicit configuration regression CI, installed package and native comparative acceptance stay unchanged.
- Fresh API-only Rails uses the convenience helper, ordinary generators and doctor; no automatic route or credential.
- Missing security collaborators and incorrect mappings fail closed; authorization denials verified.
- No automatic integration with arbitrary app login models, dynamic custom HTTP resource support, backward Ruby/Rails matrix or production certification.
- Version remains 0.0.1.alpha1, unpublished. R5.5/R5.6 and maintainer approval of compatibility/support policy remain open.
