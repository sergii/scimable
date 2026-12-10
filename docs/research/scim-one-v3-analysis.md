# SCIM One v3 review and GA cutline

SCIM One remains an imagined reference design. v3 clarifies the prior security decisions and narrows GA scope; it is not evidence of implementation or certification. Preserve Scimable's core, Rack transport, explicit host boundary and optional Rails integration.

The normative project proposals remain ADRs 0017-0021, amended in place rather than duplicated. Important differences from v3:

- Rails 8 uses boolean false for immediate enqueue; Rails 7.2 used :never. Same-transaction durability requires actual connection/transaction participation.
- JWT access-token validation must prevent token-type confusion and use an issuer-specific identity mapping; sub and client_id are not synonyms. Host binding is directory-specific.
- No implicit account linking during SCIM; uniqueness scopes are host/domain-specific.
- Idempotency key uniqueness excludes the payload fingerprint. A mismatch conflicts. Exact replay is post-GA and can retain personal data.
- Bulk ordering requires preservation of client intent, including conflicting writes; cycle handling is required by RFC 7644 §3.7.1. Topological ordering alone is insufficient.
- Cursor integrity is not confidentiality: HMAC over readable data does not make it opaque. A stateful random handle or an appropriate protected token is a candidate, subject to authorization, privacy and RFC 9865 acceptance.

## GA versus post-GA

GA: scoped Users/Groups and index pagination, schema/filter/PATCH engine, Rails integration, duplicate prevention, ETags, metadata-only audit, optional durable handoff, explicit directory profiles and live provider acceptance. Optional auth helpers do not turn Scimable into an authorization server.

Post-GA: Bulk, RFC 9865 cursor pagination, optional exact response replay, more providers, event extensions and operational ecosystem. No extra batch is introduced. No runtime changes made by this review.

## Primary references

- RFC 7644 §§3.3, 3.7, 3.7.1, 3.14, 6: https://www.rfc-editor.org/rfc/rfc7644.html
- RFC 9865, including §2.1 and Security Considerations: https://www.rfc-editor.org/rfc/rfc9865.html
- RFC 8725 §3: https://www.rfc-editor.org/rfc/rfc8725.html
- RFC 9068 §§2.2, 4: https://www.rfc-editor.org/rfc/rfc9068.html
- Rails 8.1 Active Job guide and API: https://guides.rubyonrails.org/v8.1/active_job_basics.html ; https://api.rubyonrails.org/v8.1/classes/ActiveJob/Enqueuing.html
