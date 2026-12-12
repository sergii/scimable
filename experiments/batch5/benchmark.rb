# frozen_string_literal: true

# This runner uses the existing disposable schema, never an existing database.
require_relative 'scale_test'

class Batch5BenchmarkTest < Batch5ScaleTest
  Batch5ScaleTest.instance_methods(false).grep(/^test_/).each { |name| undef_method name }
  def test_local_page_latency_sample
    keys = { tenant_key: SCOPE.tenant_key, directory_key: SCOPE.directory_key }
    CRMable::User.insert_all!((1..1000).map { |i| keys.merge(scim_id: "u#{i}", user_name: "User #{i}", name_key: "user #{i}", active: true) })
    CRMable::Group.insert_all!((1..10).map { |i| keys.merge(scim_id: "g#{i}", display_name: "Group #{i}", name_key: "group #{i}") })
    CRMable::Membership.insert_all!((1..10).flat_map { |g| (1..1000).map { |i| keys.merge(group_id: "g#{g}", user_id: "u#{i}") } })
    queries = 0
    subscriber = ->(*args) { queries += 1 if args.last[:sql]&.match?(/SELECT.*scim_memberships/i) }
    path = '/Groups?count=10'
    3.times { assert_equal 200, raw('GET', path).status }
    times = []
    ActiveSupport::Notifications.subscribed(subscriber, 'sql.active_record') do
      20.times do
        start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
        response = raw('GET', path)
        times << (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
        assert_equal 200, response.status
      end
    end
    assert_equal 20, queries
    times.sort!
    db = ActiveRecord::Base.connection_pool.with_connection(&:adapter_name)
    puts "BENCHMARK #{JSON.generate(database: db, memberships: 10_000, groups: 10, samples: times.size, warmups: 3, p50_ms: times[9].round(3), p95_ms: times[18].round(3), membership_queries_per_page: queries / times.size)}"
  end
end
