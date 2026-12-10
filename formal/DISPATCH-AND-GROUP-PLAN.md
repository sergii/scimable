# Dispatch and group-plan evidence

2026-12-10: local Linux x86_64, pinned Quint 0.35.0, Ruby 3.3.8.
Type checking and simulation passed for both models. The Ruby witnesses
replayed 32 traces of 31 states each per model (1,984 states total), with
all action names observed. Each Minitest file reported 2 tests, 67 assertions,
0 failures, 0 errors and 0 skips. Runtime files matched the current PR blobs.

Dispatch: authorization callbacks precede adapter calls; false and truthy
string decisions deny; unknown credentials and malformed requests never
dispatch. Three synthetic scopes use a shared resource ID and untrusted
payload hints. The observer records callbacks, outcomes, scope and per-scope
write counters. This is not a database isolation proof, nor coverage of the
separate Authentication class, every HTTP operation or host token handling.

Group plan: two eligible members; exact added/removed set deltas; duplicate
input, replacement, removal, clearing and three invalid command classes.
The witness checks input preservation, frozen plan containers and unique
output elements. The resolver is synthetic; nested groups and persistence
are out of scope. Simulation is bounded sampling, not exhaustive verification.

The expanded script/run-quint-mbt runs both witnesses in addition to the
original one-member model. Its integrated remote run remains to be checked.
No production runtime files or dependencies are changed.
