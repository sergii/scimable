# ADR 0013: Separate group membership plans from persistence and authorization

Status: Accepted for experimental core

A SCIM group is an external directory resource. Its membership does not automatically grant application roles or delete users. Keep membership planning pure Ruby, with an explicit scoped member resolver and an immutable change plan. Resolve additions and replacement targets fail-closed before returning changes. Reject cross-scope and missing references without distinguishing them in public error messages. Treat removal of an absent member as a no-op at the planning layer; stale member cleanup does not require a successful lookup.

The trusted caller owns group-level authorization, scoped snapshot retrieval, role policy, transactional writes, and concurrent update handling. The planner is not a security boundary on its own. Transport-level SCIM errors and PATCH grammar are separate from the planning API. Keep Groups unadvertised until an actual HTTP implementation and discovery regressions are verified.
