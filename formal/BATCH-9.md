# Batch 9: Veil proof, driver compatibility and mutation survivors

Local Linux x86_64, Ruby 4.0.10, Quint 0.35.0, Mutant 0.17.0.
Targeted partial checkout; no runtime files changed.

## Membership mutation audit

Reviewed all 31 surviving mutations from batch 8 using `mutant session subject`.
Added three tests (26 assertions, zero failures) for array/string subclasses,
malformed identifiers including UTF-16LE and truthy nonstrings, validation of
removals before resolver calls, and a replacement/removal conflict. Rerun with
original unit tests and batch-8 properties: 299/319 killed (93.73%), 20 alive,
zero timeouts. Eighteen survivors alter exception messages only; two replace
strip with lstrip or rstrip in the emptiness predicate. The latter are
candidate equivalent mutations for ordinary strings; not proven equivalent
for arbitrary Ruby subclasses. No message assertions added just to raise score.

## Broader mutation audit (exploratory)

Selected witness tests, not the complete existing unit suite: 3 subjects
(Authentication#call, Provisioning#call, GroupChanges#patch), 265 mutations,
185 killed, 80 alive, no timeouts. A separate UserWire#apply_replacement
experiment completed 115 mutations with 1 kill. This selected the module's
instance method; real callers use the module_function singleton copy. Do not
interpret this as coverage of the public wire entry point. The broader
UserWire* run (14 subjects, 2364 mutations) timed out and has no valid score.
The next audit needs the original unit tests, correct instrumentation of
module_function entry points and per-subject selection. The experimental
selected_mutation_contracts.rb is copied into test/model_based/selected_contracts_test.rb
in a temporary checkout, alongside dispatch and security_lifecycle witnesses;
run mutant with their existing runtime requires and explicit method matchers.

## External driver

Fresh Quint traces, 32 x 31 states each, for dispatch, group_plan,
authentication, active_lifecycle, patch_atomicity, tenant_isolation: all
192 traces / 5952 states replayed by quint_driver 0.2.0. With the earlier
one-member model, all seven models have now passed replay. The compatibility
adapter reuses existing Ruby witnesses via private Quintable internals; this
is an experiment, not a public dependency or independent business oracle.
Only the earlier simple model was tested in Hegel state-machine mode.

## Offline Veil

Bootstrap run 48468942351; manifest artifact 16365945257; parts 00-06
16366210281, 16366045550, 16366035679, 16365184695, 16365990238, 16365815646,
16365860600. All seven part hashes and assembled archive SHA256
c11890e4b0ae39398f0dfae7900c6016aa0a915dcbdd672bb2e9de16f5b30504 matched.
Extracted workspace ~5 GiB. Corrected extracted owner (git refused the
runner-owned dependency repositories). Elan 4.2.4, Lean 4.35.0, Lake 5.0.0.
Upstream semaphore model/proof blob hashes matched the pinned fixtures;
offline proof smoke exit 0, guard-removal negative control exit 1.

Actual Scimable GroupPlan `validMembers` proof passed twice; second run
exit 0 (18972 ms). Replacing the addAlice action's member with foreign made
proof fail, exit 1. The negative proof run reported a missing generated
inductiveness theorem and an upstream counterexample-display error; no
counterexample trace is claimed. The proof concerns one named invariant
of the Quint model, not all membership deltas or Ruby implementation.
TenantIsolation candidate reached Lean elaboration but failed with kernel
application type mismatch (Prop vs Bool). No isolation model proof claimed.
The existing unified report and invariant catalog remain conservative;
this separately recorded Veil result is not yet an integrated proof gate.

Reproduce with imported workspace, QUINT_HOME and ELAN_HOME pointing to the
verified extracted directories, and ELAN_HOME/bin on PATH:

    quint verify --backend veil --main GroupPlan --invariants validMembers --proofs formal/veil/group_plan_proofs.lean formal/quint/group_plan.qnt

## CI repair

Remote run 48473177856 passed MBT, bounded verification, Lean and core Ruby
unit tests but failed loading the isolated installed gem. The old failure
was not reproducible locally. Standalone script now clears all inherited
Bundler environment variables and uses the same Ruby to invoke RubyGems
with an explicit installation directory, then checks the activated gem's
location. Local Ruby 4 acceptance under bundle exec passed. Remote CI for
the change remains required. No separate Quintable release.
