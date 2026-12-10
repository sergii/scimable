// Host credential verification is assumed; model the adapter boundary.
module Authentication {
  type Snapshot = { outcome: str, calls: int, scope: str, actor: str }
  var state: Snapshot
  action init = state' = { outcome: "initial", calls: 0, scope: "", actor: "" }
  action malformed = state' = { outcome: "unauthorized", calls: 0, scope: "", actor: "" }
  action absent = state' = { outcome: "unauthorized", calls: 0, scope: "", actor: "" }
  action unknown = state' = { outcome: "unauthorized", calls: 1, scope: "", actor: "" }
  action wrongType = state' = { outcome: "unauthorized", calls: 1, scope: "", actor: "" }
  action verifierFailure = state' = { outcome: "ioerror", calls: 1, scope: "", actor: "" }
  action acceptA = state' = { outcome: "ok", calls: 1, scope: "a/one", actor: "actor-a" }
  action acceptB = state' = { outcome: "ok", calls: 1, scope: "b/one", actor: "actor-b" }
  action step = any { malformed, absent, unknown, wrongType, verifierFailure, acceptA, acceptB }
  val failClosed = state.outcome == "ok" or (state.scope == "" and state.actor == "")
  val validPrincipal = state.outcome != "ok" or (state.calls == 1 and ((state.scope == "a/one" and state.actor == "actor-a") or (state.scope == "b/one" and state.actor == "actor-b")))
}
