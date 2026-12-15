# frozen_string_literal: true

require "json"
reports = ARGV.map { |file| JSON.parse(File.read(file)) }
expected = %w[scimable/native scimable/embedded scimitar/native scimitar/batch-lookup].sort
profiles = reports.map { |r| "#{r.fetch('provider')}/#{r.fetch('profile')}" }
abort "Unexpected profiles" unless profiles.sort == expected
abort "Different environments" unless %w[database ruby rails commit suite].all? { |key| reports.map { |r| r.fetch(key) }.uniq.one? }
ids = reports.first.fetch("scenarios").map { |s| s.fetch("id") }
abort "Unexpected contracts" unless ids.size == 14 && ids.uniq.size == 14
reports.each do |r|
  rows = r.fetch("scenarios")
  abort "Different contract IDs" unless rows.map { |s| s.fetch("id") } == ids
  abort "Invalid outcome" unless rows.all? { |s| %w[PASS FAIL BLOCKED ERROR].include?(s.fetch("outcome")) }
  abort "Scimable regression" if r.fetch("provider") == "scimable" && rows.any? { |s| s.fetch("outcome") != "PASS" }
end
puts "| Shared contract | #{profiles.join(' | ')} |"
puts "|" + "---|" * (profiles.size + 1)
ids.each_with_index do |id, i|
  puts "| #{id} | #{reports.map { |r| r.fetch('scenarios')[i].fetch('outcome') }.join(' | ')} |"
end
puts
reports.each do |r|
  puts "#{r.fetch('provider')}/#{r.fetch('profile')}: #{r.fetch('scenarios').group_by { |s| s.fetch('outcome') }.transform_values(&:size)}"
end
