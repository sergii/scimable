# frozen_string_literal: true
require "json"
reports = ARGV.map { |path| JSON.parse(File.read(path)) }
abort "Expected exactly both providers" unless reports.map { |r| r.fetch("provider") }.sort == %w[scimable scimitar]
abort "Different commits or toolchains" unless %w[commit ruby rails].all? { |k| reports.map { |r| r.fetch(k) }.uniq.one? }
ids = reports.first.fetch("scenarios").map { |row| row.fetch("id") }
abort "Missing or duplicate scenarios" unless ids.size == 14 && ids.uniq == ids
reports.each do |report|
  scenarios = report.fetch("scenarios")
  abort "Different scenarios" unless scenarios.map { |row| row.fetch("id") } == ids
  abort "Invalid result" unless scenarios.all? { |r| %w[PASS FAIL BLOCKED ERROR].include?(r.fetch("outcome")) }
end
puts "| Scenario | #{reports.map { |r| "#{r.fetch('provider')} #{r.fetch('version')}" }.join(' | ')} |"
puts "|---|---|---|"
ids.each_with_index do |id, i|
  title = reports.first.fetch("scenarios")[i].fetch("title")
  puts "| #{id}: #{title} | #{reports.map { |r| r.fetch('scenarios')[i].fetch('outcome') }.join(' | ')} |"
end
