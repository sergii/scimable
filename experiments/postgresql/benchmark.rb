# frozen_string_literal: true

require_relative "adapter"

admin = PG.connect(ENV.fetch("SCIM_LAB_ADMIN_URL"))
abort "Disposable database required" unless admin.db == "scim_lab"
connect = -> { PG.connect(ENV.fetch("SCIM_LAB_APP_URL")) }
adapter = PostgresReferenceAdapter.new(connection_factory: connect, kind: :users)
scope = Scimable::Scope.new(tenant_key: "bench", directory_key: "one")
queries = { indexed_lookup: Scimable::ListQuery.new(start_index: 1, count: 100, attribute: :user_name, value: "user-000001"),
  count_only: Scimable::ListQuery.new(start_index: 1, count: 0), first_page: Scimable::ListQuery.new(start_index: 1, count: 100) }
puts JSON.generate(postgresql: admin.exec("SHOW server_version")[0].fetch("server_version"), ruby: RUBY_VERSION, samples: 30, connection_per_call: true)
[1_000, 10_000, 100_000].each do |size|
  admin.exec("TRUNCATE scim_lab.memberships, scim_lab.groups, scim_lab.users")
  admin.exec_params("INSERT INTO scim_lab.users SELECT 'bench','one', lpad(n::text,6,'0'), 'user-'||lpad(n::text,6,'0'), 'user-'||lpad(n::text,6,'0'), true FROM generate_series(1,$1::integer) n", [size])
  admin.exec("ANALYZE scim_lab.users")
  queries.each do |kind, query|
    run = -> { adapter.call(scope: scope, operation: :list, resource_id: nil, payload: nil, query: query) }
    3.times { run.call }
    samples = Array.new(30) do
      start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      result = run.call
      raise "Invalid benchmark result" unless result.total_results == (kind == :indexed_lookup ? 1 : size) && result.rows.size == (kind == :indexed_lookup ? 1 : kind == :count_only ? 0 : 100)
      (Process.clock_gettime(Process::CLOCK_MONOTONIC) - start) * 1000
    end.sort
    puts JSON.generate(size: size, query: kind, median_ms: ((samples[14] + samples[15]) / 2).round(3), p95_ms: samples[28].round(3))
  end
end
admin.close
