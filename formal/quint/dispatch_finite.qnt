// Finite abstraction of Dispatch for authorizedDispatch only.
// Saturating write counts preserve whether a scope was ever written; the
// original model has unbounded counters and remains the Apalache baseline.
module DispatchFinite {
  type Snapshot = { outcome: str, calls: List[str], scope: str, writes: str -> int }
  var state: Snapshot

  action init = state' = { outcome: "initial", calls: [], scope: "", writes: Map("a/one" -> 0, "a/two" -> 0, "b/one" -> 0) }
  action unknownCredential = state' = { outcome: "unauthorized", calls: ["resolve"], scope: "", writes: state.writes }
  action malformedRequest = state' = { outcome: "invalid", calls: ["resolve"], scope: "", writes: state.writes }
  action deny = state' = { outcome: "forbidden", calls: ["resolve", "authorize"], scope: "a/one", writes: state.writes }
  action truthyDeny = state' = { outcome: "forbidden", calls: ["resolve", "authorize"], scope: "a/one", writes: state.writes }
  action writeAOne = state' = { outcome: "ok", calls: ["resolve", "authorize", "adapter"], scope: "a/one", writes: state.writes.set("a/one", 1) }
  action writeATwo = state' = { outcome: "ok", calls: ["resolve", "authorize", "adapter"], scope: "a/two", writes: state.writes.set("a/two", 1) }
  action writeBOne = state' = { outcome: "ok", calls: ["resolve", "authorize", "adapter"], scope: "b/one", writes: state.writes.set("b/one", 1) }

  action step = any { unknownCredential, malformedRequest, deny, truthyDeny, writeAOne, writeATwo, writeBOne }
  val authorizedDispatch = (state.outcome == "ok") == (state.calls == ["resolve", "authorize", "adapter"])
}
