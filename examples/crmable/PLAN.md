# CRMable - Rails greenfield reference application

Status: Incubating, local only; not yet a generated Rails application or a standalone repository.

## Purpose

A realistic, well-documented reference CRM for humans and coding agents. Demonstrate conventional Rails 8.1 architecture, explicit domain boundaries, secure multi-tenant identity and a concrete Scimable integration. Prefer clear Rails conventions, tests and documented tradeoffs over a maximal dependency list. Target Ruby 4.0.10 and Rails 8.1.4.1 initially, matching the Scimable experiment; verify versions when the project is extracted.

## Planned host features

- Accounts/organizations, users and organization memberships; CRM domain with contacts, companies and deals. Separate the directory identity from the global user and preserve unrelated organization access.
- Choose one conventional authentication and authorization implementation; demonstrate Doorkeeper integration for SCIM bearer tokens if selected. Do not require both Devise and Doorkeeper unless the host use cases warrant both. Evaluate alternatives via ADR, not simultaneous installations.
- A production-oriented relational persistence example (PostgreSQL is a proposed default, not yet implemented), migrations, constraints, transactional behavior and tests. SQLite fixtures are reference experiments only.
- `Identity::ProvisioningAudit` or `Security::AuditJournal` as meaningful host integration names. Compare Audited and PaperTrail for model history, choose a suitable approach, and design provisioning audit events including denied operations, correlation, privacy, retention and access control. Neither model history gem alone is a complete security audit trail. No generic `MyAuditAdapter` placeholder in production examples.
- Optional transactional outbox/inbox and a queue backend for actual asynchronous side effects, only when needed. Document failure handling and idempotency. No custom job framework by default.
- Local verification, fail-fast CI, fixtures, security tests, threat model, architecture decisions, onboarding documentation, reproducible setup and minimal seed data. Provide a practical agent entrypoint with evidence of test coverage and instructions; do not claim perfect security or universal Rails standards.

## Existing experiments

The `experiments/` folder preserves synthetic SQLite storage, user lifecycle, audit and outbox/inbox implementations and regression tests from Scimable checkpoints v3-v6. The group-store wrapper uses Scimable's internal normalized group planner. These are learning fixtures, not ActiveRecord production models, migrations, or a recommended database schema. The original design history is in `docs/experiment-history.md`. All imports of Scimable use `require "scimable"` so the eventual extracted project can depend on the gem rather than its repository layout. For now, run using the parent source `-Ilib` and the existing offline Rails bundle from the repository root.

## Extraction gate

Create a separate repository only after approval. Generate the Rails application, choose its dependencies and database, implement realistic adapters and replace fixtures with supported host implementations; preserve original experiment history and verify against actual host integration tests. Keep Scimable's packaged gem independent of this reference application. No real customer code, credentials or personal data.

## Doorkeeper reference integration

See `identity/README.md`. The host-side credential verifier is a local draft tested against protocol doubles only. Doorkeeper 5.9.10 real acceptance is blocked by the offline dependency bundle; do not treat this as a verified provider integration.

### External identity matching

See Scimable RFC 0017. Own directory-scoped external identifier persistence and
case-exact indexes in the host. Decide explicit matching/uniqueness policy before
adding a database constraint; duplicate matches must not silently link accounts.
The synthetic unified fixture is not a production identity mapping implementation.

### User profile mapping (RFC 0018)

Map SCIM names and contact collections to host profile/contact models. Treat
provisioned email/phone as unverified contact information, not authentication
credentials or permission grants. Host chooses normalization, database constraints,
PII handling, and update policies. The bounded HTTP fixture is not production CRM.

### Enterprise user mapping (RFC 0019)

Map employeeNumber and organizational attributes to host employment or membership
records, not global user authorization. Resolve manager references in the same
directory; define hierarchy constraints, deletion behavior, privacy and approval
policies independently. The synthetic fixture does not enforce multi-user cycle
checks or production database constraints, and no manager relationship grants
approval authority by itself.

### Okta integration profile (RFC 0020)

Host must provide stable scoped pagination ordering, explicit group matching
policy, trusted route identifiers, and durable transaction semantics. Client
labels are not identity references. Local OIN/AIW examples are not real Okta
acceptance. Password management and provider-specific policies remain host-owned.

### Protocol extraction (v21)

Use the optional `scimable/protocol` entrypoint for bounded wire mapping. Do not copy its implementations into CRMable. CRMable owns scoped persistence, reference validation, transactions, and integration configuration. The test-only controllers are not a production mount.
