// One logical command and at most two delivery attempts. The key and effect
// are durable atomically; the transport acknowledgement is not durable.
module CommitAmbiguity {
  type Snapshot = { phase: str, attempts: int, durableKey: bool, effects: int }
  var state: Snapshot
  action init = state' = { phase: "ready", attempts: 0, durableKey: false, effects: 0 }
  action beginAttempt = all {
    (state.phase == "ready" or state.phase == "unknown") and state.attempts < 2,
    state' = { ...state, phase: "open", attempts: state.attempts + 1 }
  }
  action rollbackLost = all {
    state.phase == "open",
    state' = { ...state, phase: "unknown" }
  }
  action applyCommit = all {
    state.phase == "open",
    state' = { ...state, phase: "committed", durableKey: true, effects: if (state.durableKey) state.effects else state.effects + 1 }
  }
  action loseAck = all {
    state.phase == "committed",
    state' = { ...state, phase: "unknown" }
  }
  action deliverAck = all {
    state.phase == "committed",
    state' = { ...state, phase: "acknowledged" }
  }
  action idle = state' = state
  action step = any { beginAttempt, rollbackLost, applyCommit, loseAck, deliverAck, idle }
  val atMostOnce = state.effects <= 1
  val atomicKeyAndEffect = state.durableKey == (state.effects > 0)
  val ackRequiresCommit = state.phase != "acknowledged" or (state.durableKey and state.effects == 1)
  val boundedAttempts = state.attempts >= 0 and state.attempts <= 2
}
