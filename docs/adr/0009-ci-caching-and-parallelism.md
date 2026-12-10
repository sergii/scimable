# ADR 0009: Cache dependencies and parallelize independent checks

Status: Accepted

## Evidence

CI run 48267104242 on Ruby 4.0.10 / Rails 8.1.4.1 passed all gates: 12 unit tests (83 assertions), 3 protocol probe tests (20 assertions) and 6 HTTP tests (63 assertions). Core test execution was about 0.0016 seconds and HTTP execution about 0.215 seconds. The cold Rails bundle installation took roughly 18 seconds before cache saving. Both Bundler jobs generated lockfiles, used four installation workers, and saved separate caches. These observations are from one run, not a performance benchmark.

## Decision

- Keep ruby/setup-ruby bundler-cache enabled for the core and isolated experiment bundles. It keys installed dependencies by platform, Ruby and dependency resolution; the distinct Gemfile paths keep caches separate. Do not add a redundant vendor/bundle cache or cache test results.
- Use two parallel Ruby syntax-check processes and opt independent core Minitest classes into threaded execution. CI sets MT_CPU=2. Test files must not share mutable global fixtures. New tests must opt in only after verifying isolation.
- Keep the Rails boot and HTTP suites sequential; the HTTP experiment resets shared module state, so threading its tests is unsafe.
- Keep static, unit, package and protocol gates ordered. Parallel workers inside a gate may finish after a sibling fails, but a nonzero exit prevents subsequent gates from starting.
- Continue testing only the current stable Ruby and Rails stack. Do not add a version or test-shard job matrix.

## Follow-ups

Measure warm cache behavior and end-to-end wall time before adding more workers. No speedup is claimed for the tiny current test suite. Consider committing development and experiment lockfiles before release to make resolution repeatable and avoid repeated lockfile generation. Do not cache credentials or synthetic application state.
