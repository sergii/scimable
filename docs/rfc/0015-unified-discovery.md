# RFC 0015: Unified discovery

Status: local experiment, not production SCIM conformance.

The unified test application serves ServiceProviderConfig, ResourceTypes and Schemas for both Users and Groups. Discovery uses the same host credential verifier as resource requests. Full schema URNs remain intact in route parameters. Unknown resource identifiers return 404; unsupported query parameters are rejected. No tenant records are included. The standalone Users discovery is unchanged.

Only the limited implemented writable attribute surface is described. Group membership accepts direct user IDs; the optional input type discriminator is not returned. General patch, filter, bulk, sort, etag and password-change capabilities remain unadvertised, including where narrow subsets work. This deliberately conservative experiment is not proof of RFC 7643/7644 compliance or client compatibility. Discovery metadata, including common attributes, uniqueness and mutability, still needs a conformance review. Do not enable a production mount based on this experiment.
