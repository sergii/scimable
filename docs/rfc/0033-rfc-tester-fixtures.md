# RFC 0033: Valid Group fixtures for external conformance

Status: local alpha development evidence, not an RFC certification.

The bounded Group schema describes `members.value` as a direct User identifier, without a `$ref` field. scim2-tester 0.6.6's random fixture generator creates referenced resources when a reference-typed field is present, but otherwise invents random string values. The raw suite produces seven Group errors before the intended assertions because the synthetic host rejects nonexistent member IDs. Preserve that rejection and retain the raw report.

The test-only adapter in `experiments/external/scim2_tester_fixtures.py` wraps the upstream fixture-generation hook, creates real Users using the tester's existing resource manager and substitutes those IDs before serialization. It does not rewrite HTTP requests or responses in transit, change the advertised schema, skip checks, or alter outcomes. It restores the original hook, pins the tester version, and records every substitution. Use only with the disposable test host. This is a fixture adaptation, not an upstream tester fix. No runtime code changes.

At seed 7644 the unmodified suite records 142 passed, 7 failed, 8 skipped. The adapted suite records 163 passed, 0 failed, 8 skipped: six previously blocked projection scenarios yield 18 checks, and the replacement scenario yields three. All seven additional Users were created and deleted through SCIM, verified by response IDs and HTTP statuses. The denominator changes because checks previously stopped at fixture setup. PATCH remains deliberately unadvertised and untested by this suite. Do not equate these results to full standards conformance or provider certification.
