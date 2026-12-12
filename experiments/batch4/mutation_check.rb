# frozen_string_literal: true

require 'open3'
require 'tmpdir'
require 'fileutils'
require 'json'
require 'rbconfig'

# Targeted negative controls, not a general mutation-coverage score.
root = File.expand_path('../..', __dir__)
mutations = [
  ['opaque_expiry', 'credentials.rb', 'now < record.expires_at', 'now <= record.expires_at'],
  ['opaque_revocation', 'credentials.rb', '&& record.revoked_at.nil?', ''],
  ['profile_pin', 'credentials.rb', 'compatibility_profile: profile)', 'compatibility_profile: :legacy)'],
  ['jwt_signature', 'jwt_access.rb', "keys.key(header['kid'], now).verify('SHA256', signature, parts.first(2).join('.'))", 'true'],
  ['jwt_expiry', 'jwt_access.rb', "now < claims['exp']", "now <= claims['exp']"],
  ['jwks_expiry', 'jwt_access.rb', 'now < @valid_until', 'now <= @valid_until'],
  ['budget_off_by_one', 'policies.rb', 'entry[1] >= @limit', 'entry[1] > @limit'],
  ['outbox_rejection', 'observability.rb', "raise TypeError, 'Outbox write rejected' if @outbox && !@outbox.call(event).equal?(true)", '@outbox&.call(event)']
]
results = mutations.map do |name, file, before, after|
  Dir.mktmpdir('scimable-mutation-') do |dir|
    FileUtils.cp_r(File.join(root,'lib'),dir)
    path = File.join(dir,'lib/scimable/enterprise',file)
    original = File.read(path)
    abort "Mutation anchor mismatch: #{name}" unless original.scan(before).size == 1
    File.write(path,original.sub(before,after))
    output, status = Open3.capture2e(RbConfig.ruby,"-I#{dir}/lib",File.join(root,'experiments/batch4/acceptance_test.rb'))
    summary = output.match(/(\d+) runs, (\d+) assertions, (\d+) failures, (\d+) errors, (\d+) skips/)
    # Require executed tests and an assertion failure, not an infrastructure error.
    killed = status.exitstatus == 1 && summary && summary[1].to_i.positive? && summary[3].to_i.positive? && summary[4].to_i.zero? && summary[5].to_i.zero?
    {name:name,killed:!!killed,summary:summary&.to_s,exit_code:status.exitstatus}
  end
end
puts JSON.pretty_generate(results)
exit(results.all? { |row| row[:killed] } ? 0 : 1)
