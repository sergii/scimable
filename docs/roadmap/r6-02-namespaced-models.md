# R6.2 - Namespaced dedicated models and generator

Status: merged in PR #31; fresh installed Rails acceptance rerun successfully by Patch C and Patch D. Existing explicit mappings remain supported.
Baseline: 96aa1662f635d437300fd448cda047d41945c975.

Default new installs generate Scim::Directory, Scim::User, Scim::Group and Scim::Membership as plain application-owned ActiveRecord models with explicit existing table names. No change to protocol, storage schema, existing mapping API or model behavior. The initializer remains non-operational. No embedded mode or new global configuration API in this batch.

Preflight refuses legacy flat files, an explicit app/models/scim.rb, conflicting custom model files, and an existing generated migration with missing model files before writing anything. Conservative file-based checks are not a universal constant collision detector. Applications using custom namespaces or renamed models retain explicit mappings; do not rerun the installer to migrate them. Generated model files must remain unchanged for automated reruns; custom edits require manual review. Existing migration content is preserved.

Acceptance: fresh installed package creates all four namespaced models, no flat files or implicit route/credential, repeat install yields one migration, Zeitwerk check, migrate, doctor and scoped HTTP CRUD/rollback. Legacy preflight checked in fresh app; legacy/custom/namespace/migration conflict cases tested without writes in Batch 3. Existing explicit model fixtures remain unchanged on SQLite/PostgreSQL. No change to business models or deployed CRMable.

Follow-up R6.3 uses CRMable's existing flat model layout until its explicit namespace migration is reviewed. R6.14-R6.17 implement mode selection and embedded generators separately. R5 security/publication gates remain open.
