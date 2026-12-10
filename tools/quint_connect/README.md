# Quint Connect for Ruby (working name)

An experimental, application-independent offline replay kernel for model-based
testing. It lives outside Scimable's runtime and packaging boundary. This is
not an official Quint project or a published RubyGem.

Use a fresh driver per trace; map each named action to an explicit callable and
supply an observer that returns the implementation's abstract state using
string keys. The initial action is required and its observed state is checked.
Every subsequent state must match exactly. Unknown actions, malformed metadata,
and mismatches fail, never silently skip. Handlers receive only picks, not
expected states. Use synthetic, non-sensitive data: errors print snapshots.

Current scope: plain JSON snapshots and raw JSON nondeterministic picks.
No generalized ITF tagged-value codec, CLI invocation, trace shrinking,
automatic discovery, concurrency scheduler, RSpec dependency, or proof engine.
The initial fixture is hand-authored, not emitted by Quint. Compatibility with
real version-pinned Quint traces is an explicit next acceptance gate.

The extraction target is a standalone MIT RubyGem with no dependency on SCIM,
Rails, or Scimable. Keep domain models and drivers in their consumer repositories.
