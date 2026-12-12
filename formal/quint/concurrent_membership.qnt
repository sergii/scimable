// Two concurrent additive PATCH requests; a finite host transaction model.
// The safe commit represents an atomic delta, not a claim about actual SQL.
module ConcurrentMembership {
  type Snapshot = { members: Set[str], committed: Set[str], reads: str -> Set[str], phases: str -> str }
  pure val actors = Set("bob", "carol")
  var state: Snapshot
  action init = state' = { members: Set("alice"), committed: Set(), reads: Map("bob" -> Set(), "carol" -> Set()), phases: Map("bob" -> "idle", "carol" -> "idle") }
  action readMember(a: str): bool = all {
    state.phases.get(a) == "idle",
    state' = { ...state, reads: state.reads.set(a, state.members), phases: state.phases.set(a, "read") }
  }
  action commitMember(a: str): bool = all {
    state.phases.get(a) == "read",
    state' = { ...state, members: state.members.union(Set(a)), committed: state.committed.union(Set(a)), phases: state.phases.set(a, "done") }
  }
  action readBob = readMember("bob")
  action readCarol = readMember("carol")
  action commitBob = commitMember("bob")
  action commitCarol = commitMember("carol")
  action idle = state' = state
  action step = any { readBob, readCarol, commitBob, commitCarol, idle }
  val noLostUpdate = state.members == Set("alice").union(state.committed)
  val validMembers = state.members.subseteq(Set("alice").union(actors))
  val commitMatchesPhase = actors.forall(a => (state.phases.get(a) == "done") == state.committed.contains(a))
}
