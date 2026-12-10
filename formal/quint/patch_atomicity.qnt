// Pure planning/snapshot boundary, not a persistence transaction guarantee.
module PatchAtomicity {
  type Snapshot = { name: str, email: str, outcome: str, groupName: str, members: Set[str], groupOutcome: str }
  var state: Snapshot
  action init = state' = { name: "Alice", email: "old@example.test", outcome: "initial", groupName: "Original", members: Set(), groupOutcome: "initial" }
  action userSuccess = state' = { ...state, name: "Updated", email: "new@example.test", outcome: "ok" }
  action userRejectEarly = state' = { ...state, outcome: "invalidPath" }
  action userRejectLate = state' = { ...state, outcome: "noTarget" }
  action groupSuccess = state' = { ...state, groupName: "Updated", members: Set("alice"), groupOutcome: "ok" }
  action groupRejectLate = state' = { ...state, groupOutcome: "invalid" }
  action groupClear = state' = { ...state, members: Set(), groupOutcome: "ok" }
  action step = any { userSuccess, userRejectEarly, userRejectLate, groupSuccess, groupRejectLate, groupClear }
  val validMembers = state.members.subseteq(Set("alice"))
  val userValuesPaired = (state.name == "Alice" and state.email == "old@example.test") or (state.name == "Updated" and state.email == "new@example.test")
}
