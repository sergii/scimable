# frozen_string_literal: true

# Reproducible fixture-source inventory, not a proxy for developer time.
# Shared auth/schema/reset boilerplate is deliberately outside the segments.
def segment(path, first, last)
  lines = File.readlines(File.join(__dir__, path))
  from = lines.index { |l| l.include?(first) } or abort "Missing start #{first}"
  to = ((from + 1)...lines.size).find { |i| lines[i].include?(last) } or abort "Missing end #{last}"
  lines[from...to].count { |l| !l.strip.empty? && !l.lstrip.start_with?("#") }
end
puts "| Fixture segment | Nonblank noncomment LOC |"
puts "|---|---:|"
puts "| Scimable embedded configuration | #{segment('scimable_host.rb', 'CONFIG = if ENV', 'elsif ENV["COMPARISON_SUITE"]')} |"
puts "| Scimitar User model/mapping | #{segment('scimitar_host.rb', 'class ComparisonUser <', 'class ComparisonGroup <')} |"
puts "| Scimitar Group model/mapping | #{segment('scimitar_host.rb', 'class ComparisonGroup <', 'class ComparisonUsersController <')} |"
puts "| Scimitar controller integration | #{segment('scimitar_host.rb', 'class ComparisonUsersController <', 'Scimitar.engine_configuration =')} |"
puts
puts "Dedicated baseline delegates to CRMable.configure; generator, migration, constraints, scope, policy and app setup costs are not represented by these segment counts. Scimitar segments include optional parity branches. No like-for-like LOC ranking or developer-time claim."
