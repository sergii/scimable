# Batch 4: bounded verification and scoped reference host

Local evidence, 2026-12-10. Linux x86_64, Ruby 3.3.8, Java 21, Quint 0.35.0,
Apalache 0.62.4 (the version pinned by Quint). The release archive was
transferred using GitHub Actions artifact 16363462165, then verified against
SHA256 8ac8488422c30d552735bae11b92a2d014d8e02e8608702acc08f9a2d8a9abb2.
The standalone Quint binary was also rechecked against its release digest.

## Local evidence

- Tenant isolation: 64 simulations, 32 exported traces of 31 states each,
  all 14 action names observed, 2 Ruby tests / 69 assertions / 0 failures,
  errors or skips. A deliberately wrong scope in the synthetic adapter
  diverged during replay. The real Provisioning dispatcher was exercised.
- Six models / 12 named state properties: Apalache bounded checking passed
  with max-steps=5. The simple one-member simulation model is not counted
  as a separate bounded check because it has no named invariant.
- The scope-confusion model mutant returned exit 1, structured violation
  status, and a two-state counterexample at max-steps=2.
- Catalog: 1 test / 220 assertions. Fresh evidence: 1 test / 40 assertions.
  No failures, errors or skips in either test.

## Reproduce

On a connected machine, fetch Apalache with script/apalache-toolchain fetch.
For offline acquisition, transfer the pinned apalache.tgz and run:

    export QUINT_HOME=/path/to/local/quint-home
    bash script/apalache-toolchain import /path/to/apalache.tgz
    bash script/apalache-toolchain prepare
    quint=$(bash script/quint-toolchain path)
    bash script/run-quint-isolation-mbt "$quint"
    ruby script/run-quint-bounded "$quint" /tmp/bounded-evidence.json
    SCIMABLE_BMC_EVIDENCE=/tmp/bounded-evidence.json ruby test/model_based/bounded_evidence_test.rb

The checker emits JSON with model hashes, property names, bound, tool versions,
exit codes, timings, and negative-control evidence. It rejects missing or
mismatched structured results, timeouts, and unexpected violations. The
first combined local run timed out at the final negative control; replacing
pipe capture with file-backed output and per-check process timeouts allowed
an end-to-end repeat to pass. Reports are generated, not committed as proof.

## Limits

Finite synthetic reference host with three partitions and a shared resource
ID. No production database isolation, all-operations coverage, real host
transactions, concurrency or unbounded proof claim. The Ruby witness and
symbolic check are different evidence: the former samples implementation
behavior, the latter checks only the named model properties up to a bound.
The replay-only transition properties in the catalog are not promoted to
bounded proof claims. No runtime files or dependencies changed. The local
checkout is partial; full Ruby 4.0.10 and Rails CI remain independent gates.
