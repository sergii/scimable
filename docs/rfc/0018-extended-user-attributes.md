# RFC 0018: Bounded extended User attributes

Status: local experiment; not production or provider acceptance.

References: RFC 7643 sections 2.4 and 4.1; RFC 7644 section 3.5.2.
https://www.rfc-editor.org/rfc/rfc7643
https://www.rfc-editor.org/rfc/rfc7644

The unified reference host accepts optional displayName, title, locale, name
(formatted, familyName, givenName, middleName, honorificPrefix, honorificSuffix),
emails and phoneNumbers (value, type, primary). Scimitar remains the transport
library. Raw selected profile attributes are validated before its resource
normalization, preventing coercion or loss of their original shape. Neither the
core gem nor original standalone Users experiment changes.

Create and PUT map the bounded profile into synthetic storage. PUT clears omitted
optional profile attributes, according to this fixture's replacement policy.
PATCH supports whole attribute add/replace/remove, name subattributes, and
pathless add/replace with the previously supported fields. Name objects merge
provided fields; contact replacement replaces the list; contact add appends,
removes identical entries and deselects previous primary values if a new primary
is selected. Empty or null whole optional values are cleared in this profile.
Filtered value paths are not supported. A failed operation rolls back the batch.

The proposed bounds are 1024 bytes per string, 50 entries per collection, no
control characters, and at most one primary per submitted collection. These are
fixture policies, not general RFC requirements. Email and phone values are
unverified contact data, not login identity, permissions, or proof of ownership.
No email syntax or telephone canonicalization, locale tag verification,
notification or credential handling is implied. Unsupported password and roles
remain unpersisted. Raw bodies must not be logged by production hosts.

Unified discovery describes the additional optional fields; global filter/PATCH
support remains false. No Enterprise extension, filtered contact PATCH, full
SCIM grammar, or actual Entra/Okta acceptance. Existing User request parsing
and production authorization, payload limits and persistence still need review.

CRMable owns the domain mapping: names may be profile fields, contacts may be
associated rows, and login identifiers, verified contacts, roles and memberships
remain governed by host policy. No migrations or infrastructure are introduced
into Scimable.
