// A standalone example exercising genuine nondeterministic ITF picks.
module Counter {
  var total: int
  action init = total' = 0
  action increment = {
    nondet amount = Set(1, 2, 3).oneOf()
    total' = total + amount
  }
  action step = increment
  val nonnegative = total >= 0
}
