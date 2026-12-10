# RFC 0030: Emulated Entra PATCH compatibility

Status: implemented locally; external emulator checks passed, real providers not evaluated.

## Evidence

SSOJet mock-idp v0.1.0 (Linux AMD64, GitHub Actions artifact 16351288705 from run 48442797264) sent actual loopback HTTP requests to a synthetic Rails host using the installed gem. Baseline v30: Okta 24/24, Entra 20/24. The original trace recorded methods and statuses; a fresh baseline run captured request and response bodies. The update included a filtered email-value path and `active: "True"`; the deactivation contained `active: "False"`. Four checks failed (two operations and two persisted-state checks).

## Decision

Normalize case-insensitive exact strings `true` and `false` only for the top-level active attribute during PATCH normalization, including pathless PATCH. Pass a real boolean to the host. POST, PUT, and returned snapshots remain strict. Reject whitespace, numeric and other representations. This bounded compatibility rule is shared by mounted Users endpoints; no provider-specific configuration or dependency is added.

When profile attributes are enabled, support only `replace emails[type eq "<type>"].value` with a bounded JSON string literal. Validate grammar and value before calling the host, match type case-insensitively within the host snapshot, replace every matching contact value, preserve type and primary flags, and do not mutate the original collection. Missing matches raise `noTarget`; no contact is invented. Other filtered paths, operators and verbs remain unsupported. A host adapter must apply the normalized operations within its existing transaction; final state validation, identity/access semantics and persistence remain host responsibilities.

## Verification

Two protocol regression tests and one unified HTTP test reproduced the defects before the fix. The new tests cover strict input rejection, opt-in profile scope, preservation of unrelated emails, noTarget, cross-tenant access and atomic rollback. Rebuilt installed gem passed both 24-check external suites. All existing source and installed regression suites passed. See checkpoint verification and the separate external evidence archive for raw reports and synthetic HTTP traces.

## Limitations

The independent emulator is not the real Okta or Entra service, nor is its suite a complete RFC conformance suite. The host is synthetic. No real Doorkeeper acceptance, database concurrency, or general PATCH/filter grammar is claimed. Discovery continues to advertise general PATCH/filter support as false. No commits, remote writes, publication or new runtime dependencies.
