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
locally. Real binary execution and freshly generated trace acceptance are
pending: direct DNS access to GitHub and npm is unavailable in the development
container. Simulation is not exhaustive model checking or a proof.
