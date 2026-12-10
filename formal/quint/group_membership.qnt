// Candidate model: direct membership in one scoped group.
module GroupMembership {
  var member: bool

  action init = member' = false
  action addAlice = member' = true
  action removeAlice = member' = false
  action rejectBob = member' = member

  action step = any {
    addAlice,
    removeAlice,
    rejectBob,
  }
}
