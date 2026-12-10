module

public import Quint

set_option veil.smt.trust false

quint_module "group_plan.qnt" (main := GroupPlan) (smt := true) (invariants := [validMembers, disjointDelta])

#gen_theorems

theorem validMembers_holds : holds% validMembers := by holds_by_invariants
theorem disjointDelta_holds : holds% disjointDelta := by holds_by_invariants

end GroupPlan
