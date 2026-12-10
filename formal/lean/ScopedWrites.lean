import Init

set_option warningAsError true

namespace Scimable.ScopedWrites

-- The reference store is an arbitrary total function indexed by scope.
-- Absence may be represented by choosing Option Value as the value type.
def write {Scope Value : Type} [DecidableEq Scope]
    (rows : Scope → Value) (target : Scope) (value : Value) : Scope → Value :=
  fun scope => if scope = target then value else rows scope

theorem write_reads_target {Scope Value : Type} [DecidableEq Scope]
    (rows : Scope → Value) (target : Scope) (value : Value) :
    write rows target value target = value := by
  simp [write]

theorem write_preserves_other {Scope Value : Type} [DecidableEq Scope]
    (rows : Scope → Value) (target other : Scope) (value : Value)
    (different : other ≠ target) :
    write rows target value other = rows other := by
  simp [write, different]

-- Sequential writes to one scope, including deletion when Value is Option.
def writeAll {Scope Value : Type} [DecidableEq Scope]
    (target : Scope) (rows : Scope → Value) : List Value → Scope → Value
  | [] => rows
  | value :: rest => writeAll target (write rows target value) rest

theorem writes_preserve_other {Scope Value : Type} [DecidableEq Scope]
    (target other : Scope) (different : other ≠ target)
    (values : List Value) (rows : Scope → Value) :
    writeAll target rows values other = rows other := by
  induction values generalizing rows with
  | nil => rfl
  | cons value rest ih =>
    rw [writeAll, ih, write_preserves_other rows target other value different]

end Scimable.ScopedWrites

#print axioms Scimable.ScopedWrites.write_reads_target
#print axioms Scimable.ScopedWrites.write_preserves_other
#print axioms Scimable.ScopedWrites.writes_preserve_other
