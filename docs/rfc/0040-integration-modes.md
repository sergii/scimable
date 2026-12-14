# RFC 0040: Embedded and dedicated Rails integration

Status: proposed public API, approved direction only; no new runtime behavior in this RFC.
Baseline: 7163625ea79e38921f6b3a7dabe9c876c9ce80ef.
Related: ADR 0022, RFC 0039 and [R6 roadmap](../roadmap/r6-integration-and-parity.md).

## Why

Dedicated protocol storage separates external identity from application login and access. Existing Rails applications may prefer direct mapping to their own scoped models. Support both without copying Scimitar's controller architecture or duplicating schema/filter/PATCH semantics.

## Proposed configuration

Illustrative future API, not runnable against the current alpha:

```ruby
# config/initializers/scimable.rb
# Illustrative Rails-side default; each mount resolves explicit configuration.
Scimable.configure do |config|
  config.integration_mode = :dedicated
end
```

Evaluate whether the app default belongs on RailsIntegration or a Rails configuration object instead of a new global core API. Resolve and freeze configuration when building each mount. Existing RailsIntegration.dedicated and configure/resource are the actual public entry points today. Do not silently replace them or Scimable::Rails.

```ruby
# Proposed embedded declaration
class User < ApplicationRecord
  include Scimable::Model

  scim_resource :user do
    attribute :userName, maps_to: :email
    attribute :active, maps_to: :enabled
    attribute :name do
      attribute :givenName, maps_to: :first_name
      attribute :familyName, maps_to: :last_name
    end
  end
end
```

A separate plain Ruby resource declaration must provide equivalent mapping without a mixin. A schema declares type, mutability, case sensitivity, cardinality, requiredness and return behavior. A resource definition binds schema and routes. Mapping explicitly declares readable, writable and queryable attributes, permitted reference resolvers and transformations. A storage adapter applies the compiled plan within authenticated scope and the required transaction. The illustrative declarations above are incomplete; no route is allowed until all required identity, scope, policy and transaction collaborators pass validation.

## Security and lifecycle

- Require trusted tenant AND directory from authenticated principal, explicit policy including discovery, and scoped queries/foreign references. Do not mass-assign payload keys, infer scope from request headers, allow untrusted constant lookup or auto-link by email/externalId.
- Embedded must define stable SCIM ID mapping, external ID namespace, uniqueness/collision behavior, writable attributes, group ownership and explicit delete/deactivate semantics; must not destroy a shared login when removing one directory assignment. Host callbacks cannot be treated as transaction or security proof. Reject unsupported schema/storage combinations.
- Use the same protocol validation, bounded filters/PATCH, response projection, error handling, transaction/ETag contracts, limits and discovery evidence in both modes. Capabilities are mounted-adapter-specific; a descriptor or parser alone does not imply advertised support.
- Same-pool mandatory audit/outbox writes and serialization before commit when required. No external side effects inside mutation. Embedded mode does not imply weaker isolation, nor does dedicated imply independent security certification.
- Keep profile compatibility authenticated and pinned; integration mode is unrelated to Okta/Entra protocol profile. No live Entra claim.

## Generators

Proposed commands: scimable:install --mode=dedicated (default) or --mode=embedded. Dedicated creates Scim::* models, existing scoped schema and non-operational initializer. Embedded creates explicit mapping/policy guidance and no duplicate SCIM user/group tables; any identity/directory/association storage must be deliberately planned and migrated. No generator changes existing business models without explicit action, installs permissive policy, creates token or opens routes.

Do not silently create a parallel set of model classes against an old generated schema. Detect old flat models or conflicting namespace and guide explicit migration; preserve custom and existing classes. Reruns are idempotent. Rails reloading and multi-mount config isolation must be tested. Existing projects continue with current API without forced model renames.

## Acceptance gates

1. No change to core runtime dependencies or existing dedicated/Rack behavior. Missing/invalid mode and configuration fail closed; mode chosen at build, not request time. Rails reload and independently configured mounts do not leak mappings.
2. Embedded mixin and PORO declaration compile to equivalent explicit resource mapping. Unknown attributes, unsafe transformations, unsupported query operators/paths, cross-scope references and writes are rejected. No automatic account linking.
3. Fresh Rails 8.1 on Ruby 4.0 with generated dedicated and embedded paths. Generator rerun, conflict detection, migrations, doctor, explicit policies and scoped CRUD. SQLite and PostgreSQL shared HTTP contract, negative isolation, concurrent collisions and transaction rollback tests; storage-specific constraints tested separately.
4. Both modes pass the same supported baseline; optional capabilities have individual evidence, not blanket feature parity. Record unsupported/not evaluated and provider deviations explicitly. No expected-failure promotion. Custom schema/resource, advanced query/PATCH and performance work proceed under R6 roadmap.
5. Integration mode migration needs an explicit inventory, mapping, collision resolution, access review and rollback plan; never implement switching by editing one setting alone.

## Non-goals

No mandatory application model mixin, global auto-discovery of models, separate Rails engine protocol implementation, mandatory queue, generic SSO/account linking system, new Ruby/Rails support matrix, MongoDB adapter or Basic auth merely for parity. Such additions require separate evidence and prioritization. R5 publication/security gates remain independent.
