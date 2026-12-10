#!/usr/bin/env python3
"""Independent finite-state oracle; not a Quint evaluator or SQL test."""
import json
from collections import deque
from dataclasses import dataclass, replace

ACTORS = ("bob", "carol")
BASE = frozenset({"alice"})


@dataclass(frozen=True)
class State:
    members: frozenset
    committed: frozenset
    reads: tuple
    phases: tuple


def set_at(values, index, value):
    return values[:index] + (value,) + values[index + 1:]


def successors(state, stale):
    yield "idle", state
    for i, actor in enumerate(ACTORS):
        if state.phases[i] == "idle":
            yield "read " + actor, replace(
                state, reads=set_at(state.reads, i, state.members),
                phases=set_at(state.phases, i, "read"))
        if state.phases[i] == "read":
            base = state.reads[i] if stale else state.members
            yield "commit " + actor, replace(
                state, members=base | {actor}, committed=state.committed | {actor},
                phases=set_at(state.phases, i, "done"))


def violations(state):
    if state.members != BASE | state.committed:
        yield "noLostUpdate"
    if not state.members <= BASE | set(ACTORS):
        yield "validMembers"
    if any((state.phases[i] == "done") != (a in state.committed)
           for i, a in enumerate(ACTORS)):
        yield "commitMatchesPhase"


def explore(stale=False):
    initial = State(BASE, frozenset(), (frozenset(),) * 2, ("idle",) * 2)
    paths = {initial: ()}
    queue = deque([initial])
    edges = 0
    counterexamples = {}
    while queue:
        state = queue.popleft()
        for prop in violations(state):
            counterexamples.setdefault(prop, list(paths[state]))
        for action, successor in successors(state, stale):
            edges += 1
            if successor not in paths:
                paths[successor] = paths[state] + (action,)
                queue.append(successor)
    return {"reachable_states": len(paths), "outgoing_edges_including_idle": edges,
            "max_shortest_path": max(map(len, paths.values())),
            "counterexamples": counterexamples}


def main():
    safe, mutant = explore(), explore(stale=True)
    assert safe == {"reachable_states": 13, "outgoing_edges_including_idle": 27,
                    "max_shortest_path": 4, "counterexamples": {}}
    assert mutant == {"reachable_states": 14, "outgoing_edges_including_idle": 28,
                      "max_shortest_path": 4, "counterexamples": {
                          "noLostUpdate": ["read bob", "read carol", "commit bob", "commit carol"]}}
    print(json.dumps({"mode": "independent_reference_oracle", "safe": safe,
                      "stale_write": mutant}, indent=2))


if __name__ == "__main__":
    main()
