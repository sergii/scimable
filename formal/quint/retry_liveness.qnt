// One command, two attempts, terminal success or explicit failure.
// No wall-clock, real scheduler, database or external service guarantees.
module RetryLiveness {
  type Snapshot = { phase: str, attempts: int }
  var state: Snapshot
  action init = state' = { phase: "pending", attempts: 0 }
  action start = all {
    state.phase == "pending" and state.attempts < 2,
    state' = { phase: "running", attempts: state.attempts + 1 }
  }
  action succeed = all {
    state.phase == "running",
    state' = { ...state, phase: "succeeded" }
  }
  action fail = all {
    state.phase == "running",
    state' = { ...state, phase: if (state.attempts < 2) "pending" else "failed" }
  }
  action progress = any { start, succeed, fail }
  action idle = state' = state
  action step = any { progress, idle }
  val terminal = state.phase == "succeeded" or state.phase == "failed"
  val validState = state.attempts >= 0 and state.attempts <= 2 and
    (state.phase != "running" or state.attempts > 0) and
    (state.phase != "failed" or state.attempts == 2)
  val neverTerminal = not(terminal)
  temporal eventuallyTerminal = eventually(terminal)
  temporal fairTermination = weakFair(progress, state).implies(eventually(terminal))
  temporal terminalStable = always(terminal.implies(always(terminal)))
}
