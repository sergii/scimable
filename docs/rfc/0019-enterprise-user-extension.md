# RFC 0019: Bounded Enterprise User extension

Status: Local experiment, not a production API or conformance claim.

Reference: RFC 7643 section 4.3 and RFC 7644 section 3.5.2.

The unified test-only host accepts the optional Enterprise User URN and five
string fields: employeeNumber, costCenter, organization, division, department.
POST/PUT require the extension URN in schemas when a nested extension is supplied.
PUT clears omitted optional fields in this fixture. PATCH accepts qualified
attribute paths, manager.value, and pathless extension objects; supplied fields
merge, explicit null clears fields, and removing the extension clears it entirely.
Discovery declares the extension optional, with three schemas and two resources.
General filtering and PATCH remain unadvertised.

Manager.value identifies an existing User in the authenticated tenant/directory,
not a group, externalId, email or global account. The host validates the final
state before saving, rejects self-references, and generates a local relative $ref.
The fixture accepts absent/null $ref or the exact generated relative reference;
other URI forms are rejected, never fetched. Client manager.displayName is
ignored on object input and direct writes to it are rejected; the fixture does
not return it. Deactivation retains references. Deletion clears scoped inbound
manager references in the same synthetic transaction as membership removal.
These are bounded host policies, not universal RFC requirements. Multi-user
hierarchy cycles are not checked, and production referential integrity and
concurrency require host-specific design. Manager and organizational strings
must never implicitly create roles, permissions, organization membership or
approval authority. No automatic organization lookup is performed.

String limits (1024 bytes, no control characters), supported URI shape and
reference cleanup are fixture policies. This is not a general extension parser;
unknown paths, unqualified enterprise paths, provider-specific manager formats,
enterprise attribute filters and real Entra/Okta interoperability are not verified.
No new packaged code or dependencies. CRMable owns durable storage, HR mapping,
manager hierarchy policy, authorization and audit. Existing test-only endpoints
are the only modified HTTP surface.
