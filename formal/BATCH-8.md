# Batch 8: target Ruby, external driver, property and mutation testing

Local Linux x86_64. The Ruby lab bootstrap (run 48471328193, artifact
16365033231) exported Ruby 4.0.10, a locked Gemfile, and cached gem archives.
All archive checksums passed; Bundler installed 27 gems offline with frozen
resolution. The runtime uses the original runner prefix via a local symlink
and LD_LIBRARY_PATH. The standalone lab does not change Scimable dependencies.

- JSON 2.18.3 on Ruby 4 bypasses the old Hash assignment hook. Pass
  allow_duplicate_key: false to the parser while retaining the hook for older
  JSON. Quintable core: 11 tests / 40 assertions passed on Ruby 3.3.8 and 4.0.10.
- Seeded Minitest properties: 3,000 generated scenarios, plus regression cases;
  4 tests / 21,842 assertions / zero failures on Ruby 4.0.10. Membership sets,
  exact deltas, idempotence, replacement, invalid scope/resolver, PUT omission,
  and late group rejection. No automatic shrinking in this suite.
- quint_driver 0.2.0: 16 actual Quint 0.35.0 traces (336 states) replayed against
  real GroupMemberships. Hegel machine: 100 cases passed. Disabled addAlice
  driver action produced Mismatch in both modes; Hegel reported the one-step
  failure and reproduction blob. No full-model compatibility claim.
- Direct hegeltest 0.5.1: 300 membership and 100 PUT properties; 2 tests /
  1,479 assertions passed. Deliberately corrupting the observed member set
  produced a small counterexample (current=[], add=[0], remove=[]) and a
  reproduction blob. This is a witness negative control, not a runtime mutant.
- Mutant and mutant-minitest 0.17.0, light operators, two workers, 3 subjects
  (all methods of GroupMemberships), exact original seven unit tests plus
  explicit coverage annotations in a temporary copy. Baseline 276/319 killed
  (86.52%), 43 alive. Adding generated tests: 278/319 (87.14%), 41 alive.
  Adding resolver/scope regression checks: 288/319 (90.28%), 31 alive.
  No timeouts. Both baseline and final counts repeated via run-mutation.
  The CLI warns that parser/current targets Ruby 3.3 syntax under Ruby 4;
  this audit covers the selected Ruby-3.3-compatible class only. Remaining
  mutants are not established production bugs; no global mutation score.

## Reproduce

Use the isolated Ruby 4 lab (Gemfile and lockfile in experiments/verification-lab).
Set an absolute BUNDLE_GEMFILE and BUNDLE_PATH for its installed dependencies;
set QUINT to the verified Quint executable. From the Scimable root:

    bundle exec ruby -Ilib test/property_based/scoped_contracts_test.rb
    bundle exec ruby -Ilib experiments/verification-lab/hegel_properties.rb
    mkdir -p /tmp/scimable-driver-traces
    "$QUINT" run formal/quint/group_membership.qnt --main GroupMembership --backend typescript --mbt --seed=51 --max-steps=20 --max-samples=32 --n-traces=16 --out-itf='/tmp/scimable-driver-traces/trace_{seq}.itf.json'
    bundle exec ruby -Ilib experiments/verification-lab/quint_driver_probe.rb /tmp/scimable-driver-traces/*.json
    bundle exec ruby -Ilib experiments/verification-lab/quint_driver_probe.rb --machine
    bash experiments/verification-lab/run-mutation /tmp/scimable-mutation

MUTANT=1 on either probe intentionally causes a failing witness. The Hegel
and Mutant experiments remain opt-in; no change to the runtime gem. The
seeded properties are included in the normal Rake test glob. The prior Veil
connected bootstrap succeeded; seven archive parts are available, but no
local relocation or model proof was attempted in this batch. Unified CI must
be rerun for the parser fix. No gem publication or standalone remote repo.
The full seven-model MBT pipeline also passed locally on Ruby 4.0.10:
19 tests, 1,673 assertions, zero failures/errors/skips, including the catalog.
