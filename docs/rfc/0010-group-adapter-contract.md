# RFC 0010: Reusable normalized group adapter contract

Status: Draft, local only; API subject to review.

## Boundary

A host supplies a callable group adapter accepting `scope:, operation:, resource_id:, payload:, query:` as in `Scimable::Provisioning`. The dispatcher resolves credentials and enforces explicit authorization; the trusted adapter independently scopes all reads, reference resolution and mutations. Scope identity is the pair of opaque keys, not Ruby object identity. The host owns persistence, transactions, concurrency, ID allocation and error translation. No ORM, database, authentication gem, audit storage or queue is required by this contract.

This first contract covers the experimental normalized group representation (`id`, `display_name`, `member_ids`) and commands of `GroupChanges`. It does not claim SCIM wire-format conformance, filter or pagination support, production transaction isolation, authorization correctness, audit durability or provider interoperability. For the experimental harness, missing resources raise a host-specified concrete error class; a standardized protocol error mapping remains a separate design task. Invalid member references raise `Scimable::InvalidRequest`; missing scope raises `Scimable::InvalidScope`.

## Running the tests

Opt in to the Minitest module by requiring `scimable/testing/group_adapter_contract` and including `Scimable::Testing::GroupAdapterContract` in a host test class. Supply `scimable_group_contract_fixture`, returning a hash with:

- `adapter`: a fresh callable implementing the normalized group contract;
- `scopes`: three `Scimable::Scope` objects keyed by `primary`, `foreign_tenant`, `sibling_directory`. The foreign tenant shares the directory key; the sibling directory shares the tenant key;
- `members`: five distinct string IDs keyed by `shared`, `local`, `foreign`, `sibling`, `missing`. Seed `shared` in all scopes, `local` only in primary, `foreign` only in the foreign tenant, `sibling` only in the sibling directory, and `missing` nowhere;
- `not_found`: the adapter's concrete missing-resource exception class.

Start with empty group storage for every test; provide teardown and use only disposable test fixtures. The module never creates a database or contacts a provider. It does not require Minitest at runtime or load automatically with `require "scimable"`. For examples see `test/group_adapter_contract_test.rb` (memory) and `examples/crmable/experiments/group_adapter_contract_test.rb` (relational experiment).

## Coverage

Eight scenarios check scoped reads, equivalent scope value objects, missing scope rejection, cross-scope mutation rejection, scoped member references, atomic rejection of invalid normalized batches, replace/patch/delete semantics, and detached snapshots. Test the harness itself with intentional scope leakage and partial writes before rejection. Each host must add backend-specific tests for concurrency, actual transaction rollback on infrastructure failure, authorization, ID collisions where supported and real identity lifecycle. No pass from this suite alone establishes production readiness.

## Next

Restore and run the complete existing Users HTTP regression suite without modifying it; define event semantics and provider-neutral auth contracts. Group wire routes and discovery changes require explicit approval. CRMable retains concrete persistence and delivery examples outside Scimable core.
