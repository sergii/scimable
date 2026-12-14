# RubyGems Trusted Publishing runbook (not activated)

Candidate: scimable 0.0.1.alpha1. Do not publish until the release decision and applicable gates are explicitly approved. This runbook does not create a tag, GitHub release, RubyGems owner or publisher, or grant OIDC permissions.

## One-time owner configuration

1. In the intended RubyGems owner account, configure a pending trusted publisher for the new gem scimable. Verify the name and account ownership first. For the initial push, the official credentials action needs the numeric RubyGems owner ID.
2. Configure repository owner sergii, repository scimable, workflow filename release.yml and environment rubygems-production. These are proposed names; ensure the exact names match the actual future workflow.
3. Configure that GitHub environment with required reviewer approval, restricted release refs and protected release tags. Verify that repository rules actually enforce these protections, including for administrators where supported. Do not assume the environment is protected just because its name exists.
4. Enable and confirm private vulnerability reporting separately. The available connector did not establish the settings.

## Future release workflow design

- Manual dispatch only from an explicitly approved protected version tag on reviewed main. Require tag/version equality, clean reviewed tree, exact commit evidence, current dependency audit and full CI/reference acceptance. Do not accept a user-supplied arbitrary ref or skip gates.
- Build and verify the exact gem outside the publishing job. Record SHA256, package manifest, version and commit. Retain the immutable artifact and verify it again in the publishing job.
- Use a separate job with environment rubygems-production, contents: read and id-token: write. No OIDC permission in CI or audit jobs. Use the official rubygems/configure-rubygems-credentials action pinned to c6ca7f4bac0e29c9bde8eeae0a0a986b27efa05f (v2.2.0, reviewed reference). For the first publish supply the verified owner ID as the owner input, never a long-lived API key.
- Push the verified gem artifact only, do not rebuild after approval. Verify the resulting registry version and checksum; retain release evidence and provenance. Set up artifact attestation if required and verified.
- Pin all executable workflow actions to reviewed commits and review transitive action/tool dependencies; periodically update pins deliberately.

No active publishing workflow is installed by this change. Do not create one until account/environment/tag protection and publication authorization are verified. Private reporting and production-host/live-provider acceptance remain open; no production-readiness claim is permitted.

References:
- https://guides.rubygems.org/trusted-publishing/
- https://github.com/rubygems/configure-rubygems-credentials/tree/c6ca7f4bac0e29c9bde8eeae0a0a986b27efa05f
- https://github.com/rubysec/bundler-audit/tree/v0.9.3

## Non-publishing rehearsal

The Release candidate rehearsal workflow is intentionally separate from a future release.yml. It runs with contents: read only, builds an alpha package once, verifies that same archive in isolated core and fresh API-only Rails acceptance, checks its SHA256 before and after testing, and uploads the archive, file manifest, logs and commit/toolchain/lockfile provenance. PR artifacts may be from a synthetic merge commit; use exact recorded checkout evidence. Artifacts expire after 30 days. No tag, signed attestation, protected release environment or publisher authorization is implied. For an actual release, verify all gates and build/test the reviewed protected tag with a separately approved publishing job. No active publishing workflow is created here.
