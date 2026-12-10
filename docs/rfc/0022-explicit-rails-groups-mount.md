# RFC 0022: Explicit Rails Groups mount (draft)

The first mountable candidate is a Rack endpoint, explicitly mounted by a Rails host. No Rails engine, global Scimitar configuration, automatic routes, models, migrations or default credentials are installed. This does not replace the existing Scimitar experiments. Only Groups is exposed by this endpoint; Users and discovery remain experimental.

```ruby
# config/routes.rb in the host application
require "scimable/rails"

Rails.application.routes.draw do
  mount Scimable::Rails::GroupsEndpoint.new(
    authentication: Scimable::Authentication.new(verify: directory_credential_verifier),
    authorize: group_provisioning_policy,
    adapter: group_provisioning_adapter
  ), at: "/scim/v2/Groups", as: :scim_groups
end
```

The three local variables stand for host-provided, thread-safe callable objects, constructed by the host. The verifier receives a bearer token and returns an exact AuthenticatedPrincipal or nil. The policy receives `principal:`, `scope:`, `operation:`, `resource_id:`, `payload:`, `query:` and must return literal true. The adapter receives the existing normalized provisioning keywords, not the token. It owns scoped persistence, authorization-sensitive resource matching, stable ordering and transaction semantics; raise `Scimable::NotFound` for inaccessible or absent resources, `InvalidRequest` for rejected changes, `Forbidden` for denial. Reads and mutations returning a snapshot require symbol keys `id`, `display_name`, `member_ids`; `external_id` is optional, enabled explicitly with `external_ids: true` only if the host adapter supports its normalized commands and storage. The default group planner does not support external_id. The mount does not translate old fixture-specific errors automatically. The host must ensure that DELETE succeeds only after a durable change or raise; successful adapter return is not proof of commit.

The endpoint uses the existing bounded wire profile, limits header/query/body size and refuses query duplicates, malformed JSON, invalid or mismatched resource identifiers. IDs are limited to a safe ASCII URI segment (up to 256 bytes); locations are relative to the Rack SCRIPT_NAME. This is a deliberately narrower draft contract than general SCIM. List operations load the scoped array before filtering and paging; not scalable for arbitrary directories. No automatic audit delivery, real provider acceptance, full SCIM grammar, conflict error mapping, absolute canonical URLs, or production error reporting is implemented. Host infrastructure must enforce request size before buffering, TLS, rate limits, credential redaction, operational monitoring and transaction durability. Rails middleware may reject malformed input before the mount is reached; its error handling is host-owned. Unknown adapter/verifier failures inside the mount return generic SCIM 500, not exception details. A successful response is not evidence of provider certification.

Acceptance runs in an independent Rails application with explicit custom mount and synthetic host store. The same suite is run against the privately installed gem outside the checkout. Real persistence and Users/discovery extraction are separate steps. No remote changes or release.
