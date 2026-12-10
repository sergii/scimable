# Batch 5: independent Lean reference proofs

Local evidence, 2026-12-10. Linux x86_64, Ruby 3.3.8, Lean 4.35.0
(commit eb6cafb7290e8bd5f2937522d8d804f58f02bafc). Quint 0.35.0 pins this
Lean toolchain and Veil commit 57447722e7f25f06c75cff8735d10d41697afc14.

## Toolchain acquisition

GitHub bootstrap run 48467310118 verified the upstream Linux archive SHA256
7289597a44543246c9227b8cae501767e095ce17f6d448b95fc4a8dc97268f6d,
then exported an Init-only compiler (artifact 16364116303). The derived
archive SHA256 is 89cc75b5bd07f9e0bc749ddc77f4a6f165d2e6078fc4912e70035a510110ed62.
Locally the archive and per-file checksums matched; the compiler reported the
pinned version. A corrupt archive was rejected. The derived archive digest is
specific to the reviewed export, not a reproducible upstream release digest.
The minimal toolchain does not include Lake, Veil or a full Lean SDK.

    bash script/lean-toolchain import /path/to/lean-minimal.tar.zst
    lean=$(bash script/lean-toolchain path)
    ruby script/run-lean-proofs "$lean" /tmp/lean-evidence.json
    SCIMABLE_LEAN_EVIDENCE=/tmp/lean-evidence.json ruby test/model_based/lean_evidence_test.rb
    ruby test/model_based/lean_audit_test.rb

## Local proof evidence

Three independent reference theorems in formal/lean/ScopedWrites.lean checked
with warnings treated as errors: write_reads_target, write_preserves_other,
writes_preserve_other. All depend only on propext. The last theorem uses list
induction and arbitrary scopes with decidable equality; it is not bounded by
an execution depth. It assumes every write is the defined scoped update.

Three negative controls rejected: an update that changes other scopes, a
sorry declaration, and a theorem relying on an additional axiom. The first
failure includes an unsolved goal, not just a linter failure. Ruby audit
parser: 4 tests / 11 assertions; fresh evidence validator: 1 test / 26
assertions. Zero failures/errors/skips. Local diagnostic parsing originally
failed under US-ASCII; explicit UTF-8 decoding fixed it.

Quintable's experimental LeanAudit module is standalone and development-only.
It checks compiler exit status, a trusted reviewed source hash and exact named
axiom audit lines; it is not an adversarial-proof sandbox or proof generator.
Only standard axioms are allowed. The evidence report is regenerated locally,
not a proof claim attached to the Ruby implementation or a Quint property.
The invariant catalog's proof statuses remain not_attempted.

## Quint / Veil integration: pending

The candidate proof file follows the pinned upstream Quint example. Actual
local command (from repository root):

    quint verify --backend veil --main TenantIsolation --invariants otherScopesUnchanged --proofs formal/veil/tenant_isolation_proofs.lean formal/quint/tenant_isolation.qnt

The attempt exited 1 while fetching elan v4.2.4: DNS/network fetch failed.
It never reached elaboration of the candidate file. Do not claim that the
model is accepted by Veil or that its generated theorem is checked. The full
workspace must be bootstrapped and relocated/validated before offline use.
The pinned Quint source notes that a cold Veil build is resource-intensive.
A future bootstrap should inventory the complete dependency closure, export
verified artifacts, and run an upstream positive/negative smoke test before
attempting the Scimable candidate. See the upstream lean/lakefile.lean and
quint/integration-tests/veil-smoke.md at v0.35.0.

## Boundaries

No runtime dependency or production code change. The abstract function model
is independent from tenant_isolation.qnt; no refinement or equivalence proof
links it to Quint, the Ruby dispatcher, host storage, or concurrency. A proof
of an abstract write function does not establish production tenant isolation.
