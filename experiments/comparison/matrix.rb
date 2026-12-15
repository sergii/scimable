# frozen_string_literal: true
require "json"
reports = ARGV.map { |path| JSON.parse(File.read(path)) }
extended = reports.first.fetch("suite", "baseline") == "extended"
parity = reports.first.fetch("suite", "baseline") == "parity"
expected = if extended
  %w[scimable/native scimaenaga/native scimitar/batch-lookup scimitar/native].sort
elsif parity
  %w[scimable/native scimitar/batch-lookup scimitar/native].sort
else
  %w[scimable/native scimitar/native].sort
end
actual = reports.map { |r| "#{r.fetch('provider')}/#{r.fetch('profile', 'native')}" }.sort
abort "Missing or duplicate provider profiles" unless actual == expected
abort "Different commits or toolchains" unless %w[commit ruby rails suite database].all? { |k| reports.map { |r| r.fetch(k) }.uniq.one? }
ids = reports.first.fetch("scenarios").map { |row| row.fetch("id") }
abort "Missing or duplicate scenarios" unless ids.size == (extended ? 28 : parity ? 27 : 14) && ids.uniq == ids
reports.each do |report|
  scenarios = report.fetch("scenarios")
  abort "Different scenarios" unless scenarios.map { |row| row.fetch("id") } == ids
  abort "Invalid result" unless scenarios.all? { |r| %w[PASS FAIL BLOCKED ERROR].include?(r.fetch("outcome")) }
end
puts "| Scenario | #{reports.map { |r| "#{r.fetch('provider')} #{r.fetch('version')} (#{r.fetch('profile', 'native')})" }.join(' | ')} |"
puts "|" + ("---|" * (reports.size + 1))
ids.each_with_index do |id, i|
  title = reports.first.fetch("scenarios")[i].fetch("title")
  puts "| #{id}: #{title} | #{reports.map { |r| r.fetch('scenarios')[i].fetch('outcome') }.join(' | ')} |"
end
