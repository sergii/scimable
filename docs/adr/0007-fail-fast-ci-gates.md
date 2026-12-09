# ADR 0007: Fail-fast CI quality gates

Status: Accepted

## Context

Independent workflows previously ran core and Rails protocol checks concurrently. A matrix fail-fast option cancels sibling matrix jobs but does not prevent a separate heavyweight workflow from starting before lightweight checks finish.

## Decision

Use one CI entrypoint with explicit success dependencies:

1. Static checks: whitespace lint and Ruby syntax; no Bundler install.
2. Unit tests: supported Ruby matrix, fail-fast enabled.
3. Package smoke: build, install and load on both Ruby versions, only after the entire unit matrix passes.
4. Rails protocol experiment: reusable workflow callable only from the preceding gate; boot probe before HTTP acceptance tests.

Cancel superseded runs for the same ref and set bounded job timeouts. Do not use continue-on-error or always() to bypass failed gates. Keep parallelism within equivalent matrix tiers. Add future persistent integration, browser and external-provider acceptance tests after cheaper relevant gates.

## Consequences

Slower stages do not start if an earlier stage fails. Separate jobs incur runner setup overhead; ordering is based on dependency/setup cost, not a measured timing benchmark. Actual run durations should inform future ordering. If branch protection references retired standalone workflow checks, update its required checks before merging.

Static lint currently covers whitespace and syntax, not a full Ruby style or security linter. No new lint dependency is imposed.

## Regression

The prior HTTP job 48266371011 revealed a private controller method named dispatch shadowing Rails' public dispatch entrypoint. Rename the fixture helper to dispatch_provisioning without changing test expectations. Re-run the suite to verify the fix.
