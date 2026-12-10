# ADR 0014: Offline development bundle and current Minitest

Status: Accepted for experiment

Use Minitest 6.1.0 in both core and Rails development Gemfiles. ActiveSupport 8.1.4.1 permits Minitest >= 5.1. No additional runtime dependency is introduced. Preserve Ruby 4.0.10, Rails 8.1.4.1, Scimitar 2.15.0 and the single-version fail-fast CI policy.

A relocatable Ruby 4.0.10 from jdx/ruby workflow 44429661343 was delivered as an Actions artifact and executed in the ephemeral Linux x86_64 workspace. This workspace needs a process-scoped LD_LIBRARY_PATH pointing to the system multiarch library directory; do not change system Ruby or glibc. A local group membership probe using the bundled Minitest 6.0.0 passed 7 tests and 51 assertions. This is not a verification of the 6.1.0 upgrade.

After all normal gates succeed, an additional job on same-repository PRs exports the two resolved Gemfiles, lockfiles, gem packages (including source-platform alternatives where resolution permits), Bundler package, manifest, and SHA-256 checksums. The job attempts frozen local installation in isolated bundle paths and reruns the tests with the exported locks before upload. The artifact is not a distribution and expires after seven days. No installed dependency tree, secrets, production configuration, or source code beyond the dependency manifests is exported.

On the consumer, verify SHA256SUMS, Ruby version and manifest; compare the exported Gemfiles to the checked-out source. Use the matching lockfile and set BUNDLE_CACHE_PATH and BUNDLE_PATH for each bundle, then use bundle install --local with BUNDLE_FROZEN=true. If needed, install the provided Bundler gem with gem install --local. Do not silently downgrade or fetch missing dependencies. Native gems may require matching platform libraries and build tools; a GitHub-local offline install does not prove the Debian consumer can install them. The artifact export job is experimental; authoritative verification remains the preceding CI gates.

Sources: https://rubygems.org/gems/minitest/versions/6.1.0 and https://rubygems.org/gems/activesupport/versions/8.1.4.1/dependencies
