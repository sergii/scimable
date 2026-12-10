# ADR 0020: Provider compatibility profiles

Status: Proposed; existing bounded Entra normalization remains documented legacy behavior.

Select an explicit versioned profile from trusted directory integration configuration, never User-Agent, a request parameter, payload field or untrusted header. Strict RFC behavior is the intended default for new integrations. Preserve existing alpha behavior until an explicit compatibility migration is tested and documented.

Profiles normalize only named deviations and must not bypass authentication, authorization, schema constraints, scope isolation, body limits, mutability or atomicity. Record the deviation, rationale, provider evidence, exact test vectors and removal policy. Log User-Agent only if a host has a bounded, sanitized telemetry policy; never use it for authorization.

Initial profiles: strict RFC, Microsoft Entra ID and Okta. Other providers require actual evidence. Test the same request with spoofed headers and different authorized directories, and verify that profile selection cannot change during root search. Emulator acceptance and live provider validation are separate gates.
