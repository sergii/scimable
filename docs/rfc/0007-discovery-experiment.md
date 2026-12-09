# RFC 0007: Conservative discovery metadata

Status: Proposed

Add authenticated GET endpoints for ServiceProviderConfig, ResourceTypes, ResourceTypes/User, Schemas and the User schema URI. Return standard SCIM schema identifiers and list envelopes. Expose only the synthetic User resource and its implemented writable attributes. Common SCIM attributes remain governed by RFC 7643. No Groups or enterprise extensions are advertised. Unknown resources return 404; discovery filters return 403 as recommended by RFC 7644 section 4.

The existing Users experiment supports a narrow subset of equality filtering and PATCH. Set general filter and patch capability flags to false until the full supported semantics are established. Bulk, password change, sorting and ETags remain false. The explicit metadata is an experiment, not certification or a recommendation to under-advertise implemented capabilities in a production service.

Use the same synthetic credential registry for discovery and resource requests, without querying data or calling the storage adapter. Real credential verification and tenant-specific metadata remain future integration work. Tests cover authentication, conservative feature flags, resource/schema consistency, metadata isolation, unknown resources and unsupported discovery filters.

References:
- https://www.rfc-editor.org/rfc/rfc7644#section-4
- https://www.rfc-editor.org/rfc/rfc7643#section-5
- https://www.rfc-editor.org/rfc/rfc7643#section-7
