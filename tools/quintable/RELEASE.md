# Release checklist

This directory is extraction-ready; copy its contents, including `.github`,
into the root of a separate repository. Keep the inherited MIT notice. Do not
copy the Scimable models, host witnesses, toolchain cache, or private traces.

The prepared workflow builds artifacts for Ruby 3.3, 3.4 and 4.0. It does not
publish to RubyGems or create a GitHub release. Before publication, confirm
name availability and repository ownership, select a version, pass the full
matrix on the extracted repository, inspect the gem manifest and SHA256,
configure RubyGems trusted publishing, and review the release separately.

Replay is a bounded, offline test mechanism, not a Ruby program proof.
LeanAudit is a trusted-source diagnostic auditor, not a security sandbox.
