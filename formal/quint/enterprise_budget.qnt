// Bounded directory budget model; an independent checker must validate it.
module EnterpriseBudget {
  pure val scopes = Set("a/one", "a/two")
  pure val limit = 2
  type Snapshot = { used: str -> int, before: str -> int, scope: str, allowed: bool }
  var state: Snapshot
  action init = state' = { used: Map("a/one" -> 0, "a/two" -> 0), before: Map("a/one" -> 0, "a/two" -> 0), scope: "", allowed: false }
  action attempt(s: str): bool = state' = { used: state.used.set(s, if (state.used.get(s) < limit) state.used.get(s) + 1 else state.used.get(s)), before: state.used, scope: s, allowed: state.used.get(s) < limit }
  action reset = state' = { used: Map("a/one" -> 0, "a/two" -> 0), before: state.used, scope: "", allowed: false }
  action step = any { attempt("a/one"), attempt("a/two"), reset }
  val bounded = scopes.forall(s => state.used.get(s) >= 0 and state.used.get(s) <= limit)
  val isolated = state.scope == "" or scopes.forall(s => s == state.scope or state.used.get(s) == state.before.get(s))
  val rejectedPreservesState = state.scope == "" or state.allowed or state.used == state.before
}
