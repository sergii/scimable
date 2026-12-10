// Direct membership planning, including rejected commands and exact deltas.
module GroupPlan {
  type Snapshot = { members: Set[str], added: Set[str], removed: Set[str], outcome: str }
  var state: Snapshot

  action init = state' = { members: Set(), added: Set(), removed: Set(), outcome: "initial" }
  action apply(desired: Set[str]): bool = state' = { members: desired, added: desired.exclude(state.members), removed: state.members.exclude(desired), outcome: "ok" }
  action reject = state' = { members: state.members, added: Set(), removed: Set(), outcome: "invalid" }
  action addAlice = apply(state.members.union(Set("alice")))
  action addCarol = apply(state.members.union(Set("carol")))
  action removeAlice = apply(state.members.exclude(Set("alice")))
  action replaceBoth = apply(Set("alice", "carol"))
  action clear = apply(Set())
  action rejectForeign = reject
  action rejectConflict = reject
  action rejectMixed = reject
  action step = any { addAlice, addCarol, removeAlice, replaceBoth, clear, rejectForeign, rejectConflict, rejectMixed }
  val validMembers = state.members.subseteq(Set("alice", "carol"))
  val disjointDelta = state.added.intersect(state.removed) == Set()
}
