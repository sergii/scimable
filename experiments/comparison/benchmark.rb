# frozen_string_literal: true

require "json"
require "rack/mock"
require "uri"
require "thread"
require "timeout"
provider = ENV.fetch("COMPARISON_PROVIDER")
abort "Unknown provider" unless %w[scimable scimitar].include?(provider)
require_relative "#{provider}_host"

# Identical wire workloads; exclude seed, warm-up and process startup from samples.
# Sequential allocations are process-wide Ruby allocated objects, not bytes.
class WireBenchmark
  USER = "urn:ietf:params:scim:schemas:core:2.0:User"
  GROUP = "urn:ietf:params:scim:schemas:core:2.0:Group"
  PATCH = "urn:ietf:params:scim:api:messages:2.0:PatchOp"
  SAMPLES = 20
  WARMUPS = 3
  SIZES = [50, 200].freeze

  def request(method, path, body: nil, token: "a", expected: 200)
    response = Rack::MockRequest.new(ComparisonHost.app).request(method, "/scim/v2#{path}",
      "HTTP_AUTHORIZATION" => "Bearer #{token}", "CONTENT_TYPE" => "application/scim+json",
      "HTTP_ACCEPT" => "application/scim+json", input: body ? JSON.generate(body) : "")
    raise "Unexpected HTTP #{response.status} for #{method} #{path}" unless Array(expected).include?(response.status)
    response.body.empty? ? nil : JSON.parse(response.body)
  end

  def clock = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  def percentile(values, q) = values.sort.fetch((values.size * q).ceil - 1)
  def rss_kib
    line = File.readlines("/proc/self/status").find { |row| row.start_with?("VmRSS:") }
    Integer(line.split[1]) if line
  rescue Errno::ENOENT
    nil
  end

  def seed(size)
    ComparisonHost.reset
    ids = size.times.map do |i|
      request("POST", "/Users", expected: 201, body: { schemas: [USER], userName: "user#{i}@example.test", active: true }).fetch("id")
    end
    10.times do |i|
      request("POST", "/Groups", expected: 201, body: { schemas: [GROUP], displayName: "Group #{i}", members: ids.first([size, 20].min).map { |id| { value: id } } })
    end
    request("POST", "/Users", token: "b", expected: 201, body: { schemas: [USER], userName: "user0@example.test", active: true })
    ids
  end

  def sample(name, size, &work)
    WARMUPS.times { work.call }
    GC.start
    rss_before = rss_kib
    times, sql, allocations = [], [], []
    count = 0
    subscriber = ->(*args) {
      event = args.last
      count += 1 unless event[:cached] || %w[SCHEMA TRANSACTION].include?(event[:name])
    }
    ActiveSupport::Notifications.subscribed(subscriber, "sql.active_record") do
      SAMPLES.times do
        count = 0
        before = GC.stat(:total_allocated_objects)
        start = clock
        work.call
        times << (clock - start) * 1000
        allocations << GC.stat(:total_allocated_objects) - before
        sql << count
      end
    end
    { workload: name, directory_users: size, samples: SAMPLES, warmups: WARMUPS,
      p50_ms: percentile(times, 0.5).round(3), p95_ms: percentile(times, 0.95).round(3),
      sql_p50: percentile(sql, 0.5), sql_max: sql.max,
      allocations_p50: percentile(allocations, 0.5),
      rss_before_kib: rss_before, rss_after_kib: rss_kib }
  end

  # Separate concurrency experiment: no process-wide allocation attribution.
  def concurrent(size, workers, &work)
    ready, start = Queue.new, Queue.new
    results = Queue.new
    threads = workers.times.map do
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          ready << true
          start.pop
          5.times do
            t = clock
            work.call
            results << [(clock - t) * 1000, nil]
          rescue StandardError => e
            results << [nil, e.class.name]
          end
        end
      end
    end
    Timeout.timeout(45) do
      workers.times { ready.pop }
      t = clock
      workers.times { start << true }
      threads.each(&:value)
      elapsed = clock - t
      rows = Array.new(workers * 5) { results.pop }
      times = rows.filter_map(&:first)
      { workload: "concurrent_user_list", directory_users: size, workers: workers,
        attempts: rows.size, successes: times.size, failures: rows.filter_map(&:last).tally,
        wall_ms: (elapsed * 1000).round(3), successful_requests_per_second: (times.size / elapsed).round(2),
        p95_ms: times.empty? ? nil : percentile(times, 0.95).round(3) }
    end
  ensure
    threads&.each { |thread| thread.kill if thread.alive? }
    threads&.each(&:join)
  end

  def run
    samples, concurrent_samples = [], []
    SIZES.each do |size|
      ids = seed(size)
      list = -> { doc = request("GET", "/Users?count=25"); raise "Wrong count" unless doc.fetch("totalResults") == size && doc.fetch("Resources").size == 25 }
      samples << sample("user_list", size, &list)
      samples << sample("user_fetch", size) { raise "Wrong ID" unless request("GET", "/Users/#{ids.first}").fetch("id").to_s == ids.first.to_s }
      query = URI.encode_www_form(filter: 'userName eq "user0@example.test"')
      samples << sample("user_filter", size) { raise "Wrong filter" unless request("GET", "/Users?#{query}").fetch("totalResults") == 1 }
      samples << sample("group_list", size) { raise "Wrong membership page" unless request("GET", "/Groups?count=10").fetch("Resources").size == 10 }
      active = true
      samples << sample("user_patch", size) do
        active = !active
        request("PATCH", "/Users/#{ids.first}", expected: [200, 204], body: { schemas: [PATCH], Operations: [{ op: "replace", path: "active", value: active }] })
      end
      [2, 4].each { |workers| concurrent_samples << concurrent(size, workers, &list) }
    end
    [samples, concurrent_samples]
  end
end

samples, concurrent = WireBenchmark.new.run
report = { provider: provider, profile: ENV.fetch("COMPARISON_PROFILE", "native"), version: ComparisonHost.version,
  commit: ENV.fetch("COMPARISON_COMMIT"), ruby: RUBY_VERSION, rails: Rails.version,
  database: ActiveRecord::Base.connection_pool.with_connection(&:adapter_name),
  samples: samples, concurrent: concurrent }
File.write(ENV.fetch("COMPARISON_OUTPUT"), JSON.pretty_generate(report) + "\n")
samples.each { |row| puts "BENCHMARK #{JSON.generate(report.slice(:provider, :profile, :database).merge(row))}" }
concurrent.each { |row| puts "CONTENTION #{JSON.generate(report.slice(:provider, :profile, :database).merge(row))}" }
# Do not hide errors in comparative measurements. No latency ranking threshold.
abort "Scimable concurrent workload failed" if provider == "scimable" && concurrent.any? { |row| row.fetch(:successes) != row.fetch(:attempts) }
