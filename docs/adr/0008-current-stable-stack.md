# ADR 0008: Test only the current stable Ruby and Rails stack

Status: Accepted
Date: 2026-12-09

## Decision

During early development, test one combination only: Ruby 4.0.10 and Rails 8.1.4.1. Pin Ruby in the root .ruby-version (consumed by ruby/setup-ruby in every job), and pin Rails in the isolated experiment Gemfile. Keep Scimitar 2.15.0 for the existing experiment. Do not introduce prerelease, nightly, legacy, or compatibility matrix jobs yet.

Set the unpublished core gem's minimum Ruby version to 4.0; this does not claim verification of every later Ruby version. Rails remains an experiment dependency, not a mandatory dependency of the core gem.

Retain all sequential gates from ADR 0007. Removing matrix jobs does not relax any assertions or allow later stages to run on earlier failures.

Update explicit pins when new stable releases are selected and run the full pipeline. Reconsider older Ruby and Rails compatibility before public release, based on adoption needs and evidence. Never silently downgrade to pass CI.

## Sources

- https://www.ruby-lang.org/en/news/2026/11/18/ruby-4-0-10-released/
- https://rubyonrails.org/2026/11/4/Rails-8.0.5.2-and-8.1.4.1-have-been-released
