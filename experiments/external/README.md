# Independent RFC acceptance (development only)

Requires Python 3.13 with scim2-tester 0.6.6 (use the pinned offline wheel bundle), Ruby 4.0, and a fresh private Scimable gem installation with the Rails test bundle available in GEM_PATH. The host is a disposable synthetic Rails Rack application. Never point these tests at a production directory. No additional runtime gem dependencies.

```sh
python experiments/external/rfc_run.py --mode raw --output /tmp/scim-raw \
  --ruby ruby --gem-home "$GEM_HOME" --gem-path "$GEM_PATH"
python experiments/external/rfc_run.py --mode adapted --output /tmp/scim-adapted \
  --ruby ruby --gem-home "$GEM_HOME" --gem-path "$GEM_PATH"
```

Each invocation requires a new output directory and starts a fresh host. The seed is 7644. The raw run uses the unmodified tester. The adapted run wraps only the fixture generator's `fix_reference_values` hook to replace synthetic Group member values with IDs of real Users created through SCIM and registered for cleanup. It leaves assertion logic and the HTTP exchange unchanged; the process-wide hook is restored on exit. Do not use the adapted report as an unmodified conformance result. Review the hook whenever the tester version changes. Eight generic PATCH checks remain skipped because the advertised PATCH capability is false. A green adapted run covers the discovered bounded schema, not all of RFC 7643/7644. The HTTP bridge and in-memory host are for tests, not production servers.

Outputs: `rfc-results.json`, `rfc-http-trace.json`, `fixture-events.json`, `rfc-host.log`. Console output provides the raw result summary; a nonzero failure count in the JSON is not suppressed or reclassified. The runner is diagnostic and does not yet enforce a CI gate. See RFC 0033.

### Generic PATCH diagnostic

Append `--probe-patch` to either mode to make the **disposable host only**
advertise PATCH and expose the skipped upstream checkers. This does not change
packaged discovery or establish full PATCH support. In adapted mode the pinned
adapter also wraps the two standalone Group `members` PATCH value generators;
real Users are created and registered for cleanup before assertions. The
corrected probe is expected to report one failure on `remove active`; do not
suppress it. Use a new output directory and distinguish probe from normal runs.

For a separate opt-in lifecycle diagnostic, add `--optional-active` to
`--probe-patch --mode adapted`. This changes the disposable host contract, not
assertions. The default diagnostic remains mandatory-boolean. Report both modes
separately; neither advertises generic PATCH in the shipped Discovery endpoint.

### Required external acceptance gate

`bash script/test-external` installs a fresh Scimable package and the pinned
Doorkeeper archive outside the source tree, then runs all four RFC modes, both
SSOJet profiles, independent Entra full/incremental synchronization, and real
Doorkeeper acceptance. Run it after the internal installed-gem suite. Supply
absolute paths to the previously verified offline artifacts and a fresh output
path (its parent must exist):

```sh
export SCIMABLE_PYTHON=/path/to/venv/bin/python
export SCIMABLE_MOCK_IDP=/path/to/mock-idp
export SCIMABLE_ENTRA_EMULATOR=/path/to/entra-emulator
export SCIMABLE_DOORKEEPER_GEM=/path/to/doorkeeper-5.9.10.gem
export SCIMABLE_EXTERNAL_OUTPUT=/tmp/scimable-external-results
bash script/test-external
```

Use CPython 3.13 and the hash-locked `requirements-linux-py313.txt` for Linux
AMD64. The reusable GitHub workflow builds pinned Go modules (checking module
and go.mod sums) and fetches the SHA256-verified gem archive. Local execution
assumes the supplied artifacts have already been verified. No production
credentials or live providers are used. The synthetic evidence is retained even
on a failing CI job, subject to runner/artifact availability.

`check_results.py` compares exact checker IDs, outcomes and status to the
reviewed `expected-results.json` from v37. Missing, extra, duplicate, newly
failed or unexpectedly passing checks fail the gate. Known raw fixture errors,
normal discovery skips, and the mandatory-active diagnostic failure remain
reported; these are not converted to successful assertions. Any baseline change
requires review against the saved trace and new evidence. The default profile
still does not advertise generic PATCH. The gate is a compatibility regression
check, not a certification. See RFC 0036.

### Independent generic-engine diagnostic

Run `bash script/test-generic-external` with a fresh absolute SCIMABLE_GENERIC_OUTPUT directory and the same hash-locked Python environment and Rails bundle. This installs the candidate gem in isolation, then runs scim2-tester 0.6.6 in raw and fixture-adapted modes with `--generic`. The disposable synthetic host opts into the actual FilterListQuery and prepared PATCH callbacks and a rollback-capable in-memory transaction boundary. Test-only discovery enables filter/PATCH for the diagnostic; the packaged discovery flags are unchanged. This is not a PostgreSQL adapter, live provider acceptance, or complete conformance. The evidence gate requires nonempty unique checker results, HTTP exchanges and observed calls to all four generic User/Group filter/PATCH callbacks, with no fixture adaptations in raw mode. It records observed outcomes including failures/skips and writes generic-summary.json, without rewriting or accepting a new expected-results baseline. A green diagnostic job means evidence collection succeeded, not that all upstream checks passed. Compare and review the actual results before adding any expected-results gate. The existing legacy external acceptance gate remains unchanged and required. A separate CI job avoids blocking generic evidence collection on Go emulator provisioning, without weakening any Go checksum verification or legacy gate.

### Evidence correction after the first generic diagnostic

The first run (artifact 16527412841) yielded raw 187 passed/16 failed and adapted 212 passed/6 failed; upstream scim2-tester 0.6.6 did not send filters. The generic evidence gate failed because no filter callbacks were observed. First-party HTTP filter probes now run after the independent suite, with their own assertions, trace and callback deltas. Independent outcomes and HTTP trace exclude these probes. A passing diagnostic gate requires independent User and Group PATCH calls and successful first-party User and Group filter checks, not independent filter conformance. Manager normalization uses the actual mounted reference root rather than the default path. New diagnostic evidence must be reviewed before changing any baseline.
