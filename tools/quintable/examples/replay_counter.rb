# frozen_string_literal: true

require "quintable"

class Counter
  attr_reader :total

  def reset
    @total = 0
  end

  def increment(amount)
    @total += amount
  end
end

# Keep expected states out of the action handlers.
paths = ARGV.sort
abort "Provide at least one ITF trace" if paths.empty?
amounts = []
states = 0
paths.each do |path|
  counter = Counter.new
  replay = Quintable::Replay.new(actions: {
    "init" => ->(picks) { raise "Unexpected init picks" unless picks.empty?; counter.reset },
    "step" => lambda do |picks|
      amount = picks.fetch("amount")
      raise "Invalid amount" unless [1, 2, 3].include?(amount)
      amounts << amount
      counter.increment(amount)
    end
  }, observe: -> { { "total" => counter.total } })
  states += replay.run_file(path)
end
abort "Incomplete pick coverage" unless amounts.uniq.sort == [1, 2, 3]
puts "Counter: #{paths.size} traces, #{states} states, picks #{amounts.tally}"
