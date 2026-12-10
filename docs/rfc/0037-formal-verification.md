# RFC 0037 - Formal verification and model-based testing

Status: proposed; first offline replay experiment only.

## Boundaries

Respect ADR 0015. Scimable owns normalized operations, scoped dispatch,
immutable plans, and protocol mapping. The host owns persistence, transaction
and concurrency enforcement, login policy, authentication implementation,
and durable audit. Model these assumptions separately from guarantees.
Do not imply formal verification of the Ruby implementation from a model proof.
Keep all tooling outside the packaged runtime; no new runtime dependencies.

## Order

1. Direct group membership planning: set semantics, rejected references,
   scope forwarding, conflict rejection, no mutation of inputs.
2. Dispatch: authenticate and authorize before invoking the adapter.
3. Active lifecycle: assigned true/false and opt-in unassigned; PUT omission
   preserves previous assignment. Distinguish host login policy.
4. PATCH rejection and rollback at the actual host transaction boundary.
5. Host integration: directory/tenant isolation with colliding IDs,
   persistence concurrency, audit/outbox commit consistency.
6. Lean/Veil proof experiments only after model checking and implementation
   replay are reliable. Keep external provider acceptance as independent evidence.

## Extraction

The generic runner is developed under tools/quintable as an independent
Ruby library. Scimable-specific models, trace fixtures and adapters stay in
Scimable. Extract after a real Quint-generated trace, a non-SCIM example,
a version-pinned compatibility test, and a mutation test demonstrate the API.
No separate repository or RubyGems publication is required yet.

The initial synthetic fixture and candidate model are not proof or actual
Quint compatibility evidence. No required CI gate or release claim changes
until genuine trace generation and negative controls pass. Track model
checking bounds, proof status and replay coverage independently.

## Naming and local-first development

Use Quintable as the provisional independent name. Keep local Ruby tests and offline replay first; pin the Quint CLI and evaluator, verify downloaded artifacts, and generate fresh traces before claiming compatibility. Do not duplicate quint_driver's evaluator or Hegel integration without evidence. GitHub CI independently checks locally developed changes. DNS restrictions currently prevent installing the Quint CLI in the local environment.
