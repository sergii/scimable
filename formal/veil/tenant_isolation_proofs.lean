module

public import Quint

-- Candidate integration only: this must pass Quint's proof audit before use.
set_option veil.smt.trust false

quint_module "tenant_isolation.qnt" (main := TenantIsolation) (smt := true) (invariants := [otherScopesUnchanged, readMatchesScope, rejectedPreservesState])

#gen_theorems

theorem otherScopesUnchanged_holds : holds% otherScopesUnchanged := by holds_by_invariants

end TenantIsolation
