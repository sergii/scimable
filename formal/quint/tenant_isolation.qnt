// Finite reference host: three scopes, one colliding resource ID.
module TenantIsolation {
  type Snapshot = { rows: str -> str, before: str -> str, scope: str, result: str, outcome: str }
  pure val scopes = Set("a/one", "a/two", "b/one")
  pure val initialRows = Map("a/one" -> "A1", "a/two" -> "A2", "b/one" -> "B1")
  var state: Snapshot
  action init = state' = { rows: initialRows, before: initialRows, scope: "", result: "", outcome: "initial" }
  action patch(s: str): bool = state' = { rows: state.rows.set(s, if (state.rows.get(s) == "absent") "absent" else "changed"), before: state.rows, scope: s, result: "", outcome: "ok" }
  action remove(s: str): bool = state' = { rows: state.rows.set(s, "absent"), before: state.rows, scope: s, result: "", outcome: "ok" }
  action fetch(s: str): bool = state' = { rows: state.rows, before: state.rows, scope: s, result: state.rows.get(s), outcome: "read" }
  action create(s: str): bool = state' = { rows: state.rows.set(s, if (state.rows.get(s) == "absent") "created" else state.rows.get(s)), before: state.rows, scope: s, result: "", outcome: if (state.rows.get(s) == "absent") "ok" else "conflict" }
  action patchAOne = patch("a/one")
  action patchATwo = patch("a/two")
  action patchBOne = patch("b/one")
  action removeAOne = remove("a/one")
  action removeATwo = remove("a/two")
  action removeBOne = remove("b/one")
  action fetchAOne = fetch("a/one")
  action fetchATwo = fetch("a/two")
  action fetchBOne = fetch("b/one")
  action createAOne = create("a/one")
  action createATwo = create("a/two")
  action createBOne = create("b/one")
  action deny = state' = { rows: state.rows, before: state.rows, scope: "", result: "", outcome: "forbidden" }
  action step = any { patchAOne, patchATwo, patchBOne, removeAOne, removeATwo, removeBOne, fetchAOne, fetchATwo, fetchBOne, createAOne, createATwo, createBOne, deny }
  val otherScopesUnchanged = scopes.forall(s => s == state.scope or state.rows.get(s) == state.before.get(s))
  val readMatchesScope = if (state.outcome == "read") state.result == state.rows.get(state.scope) and state.rows == state.before else state.result == ""
  val rejectedPreservesState = (state.outcome != "forbidden" and state.outcome != "conflict") or state.rows == state.before
}
