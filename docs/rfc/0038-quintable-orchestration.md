# RFC 0038 - Quintable orchestration boundary

Status: proposed direction after local compatibility experiments; no extraction
or engine migration in this batch.

## Decision

Prioritize an offline verification orchestrator and evidence format over a
second general-purpose Quint evaluator or property-based engine. Use existing
engines where their contracts are sufficient: Quint for specifications,
quint_driver for candidate implementation replay, Hegel for generation and
shrinking, Mutant for mutation analysis, Apalache for bounded checking, and
Veil/Lean for model proofs. Keep their installation optional and outside the
Scimable runtime. Do not publish a gem whose only differentiation is replay.

Retain the current Quintable strict ITF parser and replay implementation as a
reference backend until parity is established. All seven existing models
replayed with quint_driver 0.2.0; this experiment reused the same witnesses.
Only the simple membership model was evaluated in Hegel state-machine mode.
Before switching the default, compare malformed trace rejection, unknown
commands, nondeterministic picks, immutable snapshots, reproducible failure
reports and offline operation. Adapter contracts must be public, not private
instance-variable introspection. Keep the standalone counter example as a
cross-project acceptance fixture.

Evidence records must distinguish execution, bounded model checking,
mathematical proof of a model, proof of an independent reference theorem,
property generation, and mutation analysis. Each record should bind inputs,
versions, scope, assumptions, results and negative controls. Missing or
interrupted checks are not evaluated, never passed. A verified model does not
prove production Ruby code or host persistence.

No new runtime dependencies, new repository or release in this decision.
