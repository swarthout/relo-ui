# Testing and verification

Run commands from the repository root. Start with checks for the area changed;
platform integration tests require their SDKs and a simulator or emulator.

| Area | Command |
| --- | --- |
| Shared backend, including deterministic assistant fixtures | `scripts/backend test -v` |
| Rust formatting, lint and tests | `scripts/rust test` |
| Generated Python binding / CLI parity | `scripts/rust python-test` |
| Android unit suites | `scripts/android test` |
| Android real-server renderer examples | `scripts/android examples-test` |
| Android release smoke app | `scripts/android release` |
| Swift core and package tests | `scripts/ios core-test` |
| Shared Swift components | `scripts/ios components-test` |
| UIKit, examples and simulator UI | `scripts/ios examples-test` |
| Apple toolchain smoke app | `scripts/ios smoke-test` |
| Component CLI | `PYTHONPATH=components/cli python3 -m unittest discover -s components/cli/tests -v` |
| Cleanup path/state protections | `python3 -m unittest discover -s scripts/tests -v` |

Backend tests use temporary stores and deterministic fixtures; they do not make
live model calls. Tests exercise HTTP validation/caching, session isolation,
resource selection, complete document assembly, assistant persistence and behavior.
The UI asset tree is tested outside the repository to preserve backend independence.

Android's implemented behavior and tests are the parity baseline for UIKit.
The [parity matrix](ios-parity-matrix.md) records coverage and deferred work.
Shared [fixtures](../../fixtures/README.md) are inputs to ongoing regression suites.
The native galleries must mount their applicable catalog screens and verify host
service effects with the same `X-Demo-Session` identifier.

Screenshot walkthroughs are `scripts/android examples-screenshots` and
`scripts/ios examples-screenshots`. Review light/dark, larger text, narrow layouts,
RTL, busy/error/empty states, maps, focus/keyboard behavior, host navigation and
shared favorites. Cleartext permission belongs only to local demo targets.

The deployment floor is iOS 16 and Android API 24. A successful build at those
minimum targets does not establish runtime certification on every supported OS.
Physical devices, iPad, memory pressure, exhaustive accessibility and trait
combinations require additional coverage. Do not infer iOS 16 device verification
from tests run only on the installed newer simulator.

Performance and live AI evaluations are opt-in. See [performance](performance.md),
[shared-engine interactions and scrolling](interaction-performance.md),
[motion](motion.md), and [AI evaluation](../examples/ai-chat.md#verification-and-evaluation)
for methodology and remaining gates. CI packaging and platform-consumer checks are
in [the workflow](../../.github/workflows/rust-shared-core.yml).

Result bundles, screenshots and logs are local disposable output, not tracked
verification records. [Cleanup guidance](../development/artifacts.md) explains what
can be removed while retaining persistent state and required binaries.

The [motion geometry audit](motion-geometry-audit.md) records measured-radius,
retained-exit, fractional-stroke, and numeric-control regressions and their checks.
