# RFC 0006: Users lifecycle experiment

Status: Proposed

Extend the isolated Users HTTP experiment with scoped PUT, PATCH and DELETE plus a deliberately limited case-insensitive userName equality filter. Reuse Scimitar controller hooks for transport. The fixture supports only userName and active, and add/replace PATCH operations with explicit simple paths or an object value. Reject unsupported filters, paths and operations rather than silently accepting them. Preserve server-issued IDs. Validate changes on a detached copy before committing fixture updates; duplicate names and invalid patches must leave state unchanged.

PATCH active=false keeps the resource visible for subsequent updates. DELETE removes it from the SCIM-visible collection and retains a synthetic inactive copy separately. This is a fixture policy, not a production retention or storage design. No physical deletion policy for host applications is selected. Test cross-tenant and cross-directory mutations, unauthorized requests, duplicates, filter scope, reactivation and deletion visibility.

The experiment does not implement all SCIM filter and PATCH grammar, attribute projection, discovery, Groups, persistent concurrency, full RFC semantics or provider certification. Do not advertise general filtering or PATCH support until the supported contract and discovery strategy have been validated. The production adapter must evaluate reuse of full Scimitar mapping and filtering helpers rather than promoting this limited fixture parser. No host schema is committed.

References: https://www.rubydoc.info/gems/scimitar/Scimitar/ResourcesController and https://www.rfc-editor.org/rfc/rfc7644 (sections 3.4 and 3.5).
