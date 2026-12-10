# Local-first formal development

Status: adopted for formal development batches.

Develop Scimable formal specifications and Quintable in batches of three or
four related tasks. Read the exact GitHub head and verify imported source
blobs before testing. Keep a local working tree or explicitly identify a
partial checkout. Pin and verify toolchain artifacts; use GitHub Actions for
bootstrap only when direct local acquisition is unavailable.

Run syntax checks, focused Ruby tests, Quint type checking, deterministic
simulation and implementation replay locally; run negative controls for
critical witnesses. Report unavailable tests separately from passed tests.
Keep production runtime changes independent of the experimental tooling.

Transfer the cumulative patch only after local acceptance, reconcile the Git
tree and hashes against the reviewed head, then use GitHub Actions as an
independent final verifier. Do not merge or publish on the basis of local
results alone. If remote CI exposes a failure, reproduce it locally before
sending another cumulative fix where practical.

## Batch 3 scope

1. Authentication: malformed credentials, verifier results, principal and
   scope propagation, and fail-closed outcomes.
2. Active lifecycle: assigned true/false and opt-in unassigned, omitted PUT
   attributes, explicit clearing and PATCH behavior under both policies.
3. PATCH atomicity: normalization rejection and snapshot preservation on a
   late application failure. Host persistence/transaction rollback remains
   a separate acceptance boundary and is not proven by a pure replay.
4. Invariant catalog: stable identifiers, source clauses, model and witness
   links, assumptions, bounded simulation evidence and separate proof status.

No proof or production database isolation claim is authorized by this plan.
