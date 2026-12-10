# ADR 0020: Provider compatibility profiles

Status: Proposed; existing bounded Entra normalization remains documented legacy behavior.

Select an explicit versioned profile from trusted directory integration configuration, never User-Agent, a request parameter, payload field or untrusted header. Strict RFC behavior is the intended default for new integrations. Preserve existing alpha behavior until an explicit compatibility migration is tested and documented.

Profiles normalize only named deviations and must not bypass authentication, authorization, schema constraints, scope isolation, body limits, mutability or atomicity. Record the deviation, rationale, provider evidence, exact test vectors and removal policy. Log User-Agent only if a host has a bounded, sanitized telemetry policy; never use it for authorization.

Initial profiles: strict RFC, Microsoft Entra ID and Okta. Other providers require actual evidence. Test the same request with spoofed headers and different authorized directories, and verify that profile selection cannot change during root search. Emulator acceptance and live provider validation are separate gates.

## v3 clarification

Profiles for the same organization may differ by directory. Pin Okta and Entra profile selection before real-provider acceptance; do not defer their design until after the acceptance batch. Only live observed and versioned deviations justify enabling a normalization. Vendor certification requirements and conflict recovery are not universal; retain live acceptance evidence rather than assuming vendor behavior from a mock.

## First runtime increment: credential-attested profile

An immutable AuthenticatedPrincipal now accepts compatibility_profile: :legacy, :strict_rfc, :entra_id or :okta. The host verifier must obtain the value from trusted directory configuration, not the request; all credentials for a directory must agree with that configuration. The library does not own a directory database or validate the host's profile configuration against it. Legacy is the alpha-compatible default; explicitly select strict_rfc for new integrations. Only one deviation is gated here: PATCH string booleans for active (legacy and entra_id accept the existing narrow normalization; strict_rfc and okta reject it). Other existing bounded wire behavior remains unchanged. Profile names are not provider certification or full RFC conformance. Root search compares the profile on every resource reauthentication. Versioned deviation catalog, strict-by-default migration, dynamic route binding and live provider acceptance remain open.
