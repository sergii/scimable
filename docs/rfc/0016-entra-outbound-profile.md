# RFC 0016: Bounded Microsoft Entra outbound provisioning profile

Status: local experiment, not provider acceptance. Sources reviewed 2026-12-10:

- https://learn.microsoft.com/en-us/entra/identity/app-provisioning/use-scim-to-provision-users-and-groups
- https://learn.microsoft.com/en-us/entra/identity/app-provisioning/scim-validator-tutorial

Scope is provisioning from Entra into an application, not the inbound Microsoft Graph SCIM API. Synthetic fixtures are not a provider certification.

## Evidence and gaps

| Scenario | Local evidence |
| --- | --- |
| User creation, userName equality, missing results, duplicate userName, active toggle | Existing Users and unified suites |
| Group displayName equality, case-insensitive, scope-limited, before pagination | New unified HTTP test |
| Group GET/list excluding members | New unified HTTP test |
| Multi-member Add with null $ref, replay, legacy Remove with member array | New unified HTTP test |
| Foreign member, non-null $ref, nested group, unsupported filter/projection | New negative test; no writes on invalid batch |
| General SCIM filters and arbitrary attribute projection | Not implemented |
| externalId for users/groups, matching-key persistence, richer user attributes and extensions | Not implemented; user fixture may discard unsupported attributes |
| Duplicate group matching key | Not implemented; displayName is not globally or locally declared unique |
| Production Entra provisioning job and official SCIM Validator | Not evaluated |

The local group HTTP wire layer accepts only null or omitted $ref, never dereferences URLs, and normalizes the legacy remove array into existing removal commands. An absent removal target remains a no-op. Filtering is limited to a bounded quoted equality expression for displayName. Projection permits only excludedAttributes=members. Unknown query arguments for GET by ID are rejected. The list operation filters scoped in-memory rows; this is not a production query performance design. PATCH returns 200 with the updated document; the Microsoft examples may use 204, and actual provider acceptance is unverified. Discovery still does not advertise general filter or PATCH support. No core runtime or host database changes.

Next: decide host-owned stable externalId and uniqueness semantics, then exercise scoped lookup and round-trip for the agreed attribute set. Do not silently claim support for attributes that are discarded. Use actual provider validation against a deployed, isolated test endpoint only with authorization.
