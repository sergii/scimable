# frozen_string_literal: true

require "json"
reports = ARGV.map { |file| JSON.parse(File.read(file)) }
expected = %w[scimable/native scimable/embedded scimitar/native scimitar/batch-lookup].sort
profiles = reports.map { |r| "#{r.fetch('provider')}/#{r.fetch('profile')}" }
abort "Unexpected profiles" unless profiles.sort == expected
abort "Different environments" unless %w[database ruby rails commit].all? { |key| reports.map { |r| r.fetch(key) }.uniq.one? }
keys = ->(r) { r.fetch("samples").map { |s| [s.fetch("directory_users"), s.fetch("workload")] } }
expected_keys = [50, 200].product(%w[user_list user_fetch user_filter group_list user_patch])
reports.each do |r|
  abort "Missing workload" unless keys.call(r) == expected_keys
  abort "Invalid samples" unless r.fetch("samples").all? { |s| s.fetch("samples") == 20 && s.fetch("warmups") == 3 }
  abort "Missing concurrency cells" unless r.fetch("concurrent").map { |s| [s.fetch("directory_users"), s.fetch("workers")] } == [50, 200].product([2, 4])
end
puts "| Directory users | Workload | Profile | p50 ms | p95 ms | SQL p50/max | Allocations p50 | RSS before/after KiB |"
puts "|---:|---|---|---:|---:|---:|---:|---:|"
expected_keys.each_with_index do |(size, work), i|
  reports.zip(profiles).each do |r, profile|
    s = r.fetch("samples")[i]
    puts "| #{size} | #{work} | #{profile} | #{s.fetch('p50_ms')} | #{s.fetch('p95_ms')} | #{s.fetch('sql_p50')}/#{s.fetch('sql_max')} | #{s.fetch('allocations_p50')} | #{s.fetch('rss_before_kib')}/#{s.fetch('rss_after_kib')} |"
  end
end
puts
puts "| Directory users | Workers | Profile | Success/attempts | req/s | p95 ms | Failures |"
puts "|---:|---:|---|---:|---:|---:|---|"
reports.zip(profiles).each do |r, profile|
  r.fetch("concurrent").each do |s|
    puts "| #{s.fetch('directory_users')} | #{s.fetch('workers')} | #{profile} | #{s.fetch('successes')}/#{s.fetch('attempts')} | #{s.fetch('successful_requests_per_second')} | #{s.fetch('p95_ms')} | #{s.fetch('failures')} |"
  end
end
