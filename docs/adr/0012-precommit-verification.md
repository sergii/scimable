# ADR 0012: Verify changes in an ephemeral workspace before publishing

Status: Accepted

## Decision

Retrieve the current branch at a known commit, prepare changes in an isolated workspace when available, and execute the fastest applicable checks first. Inspect the diff and fix local failures before creating a logical commit through the GitHub connector. Keep the draft PR and existing CI gates as independent verification. Do not use CI as the default interactive debugging loop.

Report the actual local runtime, tests, assertions and unverified stages. A syntax check, regex probe or test on a different Ruby version is not equivalent to the target Rails HTTP suite. If the target environment is unavailable, publish only well-bounded changes with an explicit verification limitation; do not accumulate new features on failing CI. Do not downgrade the target stack or restore the legacy matrix.

## Current regression

CI run 48277187600 reported two discovery failures: a SCIM schema URN containing a dot was not retrieved. Rails dynamic segments normally treat a dot as a format separator. Constrain the schema ID to a non-slash segment and disable the optional format suffix, preserving the SCIM default format. Add a route-recognition regression while retaining existing HTTP assertions.

A local Ruby 3.3.8 probe checked the proposed route declaration and its regex (2 tests, 6 assertions passed). The workspace had no Rails, Ruby 4.0.10, Docker or working access to RubyGems/GitHub over the network. The probe did not execute Rails routing; target-stack CI remains required.

Reference: https://guides.rubyonrails.org/routing.html
