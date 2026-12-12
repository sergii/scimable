# F11.6 - Temporal verification of retry progress

Previous head 5b9c90b8709bf02d4b59a312db0c582dd9019259 passed all six
workflows: CI 48672731854, TLC 48672731904, Quint 48672731892,
PostgreSQL acceptance 48672731962, F11 witness 48672731931,
dependency audit 48672731901.

RetryLiveness is a finite abstraction of one command and at most two
attempts. It allows arbitrary idle steps. The terminal outcome can be
success or explicit failure, not necessarily successful provisioning.

- validState: safety, counter and phase bounds.
- fairTermination: weak fairness of progress implies eventual terminal
  outcome. Progress comprises start, succeed, fail, with no nonterminal
  cycle of changing states in the intended model.
- terminalStable: terminal phase cannot return to nonterminal.
- eventuallyTerminal: unconditional termination, expected to fail because
  the scheduler may idle forever. Fairness is an assumption, not proof
  that a real scheduler obeys it.
- neverTerminal: expected invariant violation to establish terminal
  reachability, not a failing production check.
- retry_stuck mutant: disables start after attempt one. Safety still
  holds, but after a failure progress is disabled and weak fairness
  cannot rescue the pending command.

Independent local Python BFS on equivalent transition rules: base 7
reachable states, 13 edges including idle, no nonterminal state without
a progress transition; terminal states succeeded(1), succeeded(2),
failed(2). Mutant 4 states, 7 edges, stuck pending(1), only terminal
succeeded(1). Base changing transitions are acyclic; under weak fairness
every fair infinite execution eventually terminates. This is a reasoning
check on the reference graph, not an actual Quint/TLC run.

New runner invokes TLC once per property and preserves raw JSON/logs,
command, model hash, result hash, exit code and expected outcome. It
distinguishes temporal checks from invariants; no finite ITF is promoted
to a liveness witness. If the version exposes a temporal property field,
the runner checks its identity; otherwise identity is the fresh
single-property invocation. Actual temporal output compatibility and
all seven expectations await CI. No claim of an exported lasso trace.

References:
- https://quint.sh/docs/builtin (weakFair)
- https://quint.sh/docs/model-checkers
- https://quint.sh/docs/quint (--temporal)

No production scheduler, retry feature, timing bound, network-fault
guarantee, or general progress guarantee is introduced. No main or
production changes. PR remains draft. Next: inspect actual temporal
evidence, then consider an independent deadlock/connection failure model.
