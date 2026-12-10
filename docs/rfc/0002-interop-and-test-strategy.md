# RFC 0002: Interoperability and test strategy

Status: Proposed

## Approach

Start with fast deterministic unit tests. Add adapter contract tests and request-level conformance checks only after the protocol integration is selected. Use publicly documented provider behavior and synthetic test data.

## Acceptance criteria for future implementation

- Authentication and authorization are checked for every resource operation.
- Requests cannot enumerate or mutate resources outside their authorized scope.
- Retries and concurrent changes have defined outcomes.
- Deprovisioning behavior is explicit and tested without assuming destructive deletion.
- Provider-specific deviations are documented and covered by regressions.
- A real provider validator or controlled end-to-end integration verifies supported capabilities.
- No passing result is reported for an unexecuted test.

## References

- https://www.rfc-editor.org/rfc/rfc7643
- https://www.rfc-editor.org/rfc/rfc7644
- https://learn.microsoft.com/en-us/entra/identity/app-provisioning/scim-validator-tutorial
