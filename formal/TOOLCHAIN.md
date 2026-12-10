# Quint offline toolchain

The first supported target is Linux x86_64. Pin the official Quint v0.35.0
standalone binary and its release SHA256 in script/quint-toolchain. No npm
install or evaluator download is needed for the selected TypeScript backend
if the standalone distribution works as documented.

Connected machine: bash script/quint-toolchain fetch.
Offline machine: transfer the original quint-linux-amd64 release file and
run bash script/quint-toolchain import /path/to/quint-linux-amd64.
Every path lookup rechecks the binary digest. Never commit the binary.

Then run bash script/run-quint-mbt from a checkout with Ruby and Minitest.
The acceptance gate typechecks the model, uses a fixed seed, requests 16
traces, replays each against Scimable and fails if a trace or action is missing.
Ordinary unit tests remain offline and do not invoke Quint.

Release: https://github.com/quint-co/quint/releases/tag/v0.35.0
The scripts passed shell syntax checks and a corrupt import was rejected
locally. Direct DNS access to GitHub and npm remains unavailable in the development
container. The verified release binary was successfully transferred via GitHub
Actions artifact 16362150665 and the GitHub MCP connector. Its SHA256 matched
the pinned release and `quint --version` returned 0.35.0.

## Initial execution evidence (2026-12-10)

Local Linux x86_64, Ruby 3.3.8, Quint 0.35.0, TypeScript backend. A small
local Minitest harness replayed traces against copies of the Quintable kernel,
GroupMemberships, Scope and Error files whose Git blob hashes matched the PR.
This was a targeted test, not a complete local Rails checkout.

| Seed | Traces | Steps per trace | States | Ruby assertions | Failures |
| --- | ---: | ---: | ---: | ---: | ---: |
| 42 | 16 | 20 | 336 | 776 | 0 |
| 43 | 1000 | 50 | 51000 | 118475 | 0 |

All four action names were observed in both runs. A negative control replacing
the addAlice action handler with a no-op diverged at step 2 (expected member
true, observed false), with exit status 1. Simulation took 42 ms and 959 ms,
respectively; Ruby replay test bodies took about 8 ms and 424 ms, excluding
process startup. These are single-run observations, not benchmark guarantees.

Independent CI fresh-trace acceptance passed: https://github.com/sergii/scimable/actions/runs/48461986446.
The workflow downloaded, verified, exported and used the binary. Simulation
is not exhaustive model checking or a proof; the current model only describes
one group and one valid member, not host persistence or general isolation.
