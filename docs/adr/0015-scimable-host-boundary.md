# ADR 0015: SCIM framework and reference host boundary

Status: Proposed local decision, pending review

Scimable is a SCIM provisioning framework, not an identity platform, OAuth server, ORM, audit database, or job framework. Own normalized SCIM operations, protocol mapping, validation, explicit authorization enforcement, scoped resource references, immutable domain plans, event vocabulary, adapter contracts and integration verification. The host owns credential issuance/rotation/revocation, authentication implementation, session management, business authorization, data models, migrations, database transactions/concurrency and external delivery. Scimable can provide optional integration helpers without requiring a specific technology. Adapter code is trusted: presence of a method or a successful configuration check does not prove actual isolation.

## Audit and activity events

Own the meaning of SCIM events and the minimum safe metadata required by a host. Distinguish attempted, rejected, failed and committed changes. Never report committed success merely because an adapter returned before the host transaction committed. Do not send raw credentials, request payloads or unrestricted exceptions to audit consumers. Do not invent a tenant scope for unknown credentials. Design an explicit host audit contract; no storage implementation, HMAC policy, retention policy, logger, mandatory audit gem or event delivery mechanism is prescribed by this decision.

An ordinary activity log or instrumentation callback is not equivalent to durable audit evidence. Audited and PaperTrail can provide model history, but authentication denials, invalid requests and provisioning-specific correlation require separate design. A host choosing mandatory durable audit must own its atomic mutation/audit transaction or another documented consistency boundary. Transactional outbox/inbox is optional when external delivery needs recovery, not a requirement for a local audit insert. No external exactly-once guarantee is implied.

## Reference host

Stage prior synthetic SQL experiments in `examples/crmable`. The future CRMable Rails application will demonstrate one concrete integration and can later be extracted into its own repository. Its database and queue choices do not become gem requirements. The preserved fixture tests document behaviors and failure cases rather than impose a universal schema. No dependency, HTTP API, remote repository or release changes are authorized by this ADR.
