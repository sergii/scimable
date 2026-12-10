// The two provider policies are independent; no assertion about login rights.
module ActiveLifecycle {
  type Snapshot = { assigned: str, optional: str, defaultOutcome: str, optionalOutcome: str }
  var state: Snapshot
  action init = state' = { assigned: "true", optional: "absent", defaultOutcome: "initial", optionalOutcome: "initial" }
  action createOmitted = state' = { assigned: "true", optional: "absent", defaultOutcome: "ok", optionalOutcome: "ok" }
  action putOmitted = state' = { ...state, defaultOutcome: "ok", optionalOutcome: "ok" }
  action setTrue = state' = { assigned: "true", optional: "true", defaultOutcome: "ok", optionalOutcome: "ok" }
  action setFalse = state' = { assigned: "false", optional: "false", defaultOutcome: "ok", optionalOutcome: "ok" }
  action patchStringFalse = setFalse
  action putNull = state' = { ...state, optional: "absent", defaultOutcome: "invalidValue", optionalOutcome: "ok" }
  action patchNull = putNull
  action removeActive = state' = { ...state, optional: "absent", defaultOutcome: "mutability", optionalOutcome: "ok" }
  action step = any { createOmitted, putOmitted, setTrue, setFalse, patchStringFalse, putNull, patchNull, removeActive }
  val assignedBoolean = Set("true", "false").contains(state.assigned)
  val optionalDomain = Set("true", "false", "absent").contains(state.optional)
}
