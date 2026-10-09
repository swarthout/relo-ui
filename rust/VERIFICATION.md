# Local proof-of-concept verification

Verified on 8 October 2026 on this arm64 Mac. This records an experiment, not
completion of the production core migration.

| Check | Result |
| --- | --- |
| Rust 1.99.0/rustfmt/Clippy, cargo-ndk 4.1.2 | Installed; compiler/tooling selected through workspace pin |
| Mobile standard libraries | All seven requested iOS/Android targets installed |
| Android NDK 28.2.13676358 | Installed under ignored `.android-dev/sdk/ndk/` |
| `scripts/rust test` | Formatting and Clippy with warnings denied pass; six Rust integration tests pass |
| Shared validation corpus | 43 positive/negative cases pass in Rust |
| Existing JSON examples | All eight Android core example documents plus two shared fixtures pass structural checks |
| `scripts/rust python-test` | 43 generated Python binding calls exactly match CLI reports and exit codes |
| `scripts/ios rust-test` | Generated Swift bindings compile and run all 43 corpus cases on macOS |
| `scripts/android rust-test` | Generated Kotlin bindings compile for JVM 11 and run all 43 corpus cases on JDK 17 via JNA |
| `scripts/ios rust-build` | Rust libraries compile for arm64 devices, arm64 simulators and x86_64 simulators with iOS deployment target 16 |
| `scripts/android rust-build` | Rust libraries compile for arm64-v8a, armeabi-v7a, x86_64 and x86 at API 24 |
| `scripts/ios core-test` | Existing Swift package XCTest suite passes: 25 tests |
| `scripts/android gradle :relo-core:test` | Existing Android core check passes; Gradle reused up-to-date results for 47 tests with zero failures/errors |
| Shell syntax and `git diff --check` | Pass |

Rust integrations additionally exercise source/JSON byte limits, depth/node limits,
UTF-8 failure, files/stdin, operational exit codes, and diagnostics that do not echo
user values. The coverage fixture intentionally includes invalid expressions and
an unknown component that pass the named structural scope; `complete` stays false.

Cross-compilation does **not** establish device execution. No XCFramework/AAR/wheel
has been published, no mobile app has been relinked against Rust, and no simulator
or Android device binding integration has been exercised. Linux binaries/wheels
and the full chat request/mocks/steps contract are not implemented or tested here.
Existing native tests are regression checks, not differential validation of the
whole Rust engine. Production runtime and backend verifier paths remain unchanged.

Generated bindings, binaries, Gradle outputs, installation logs and test logs are
under ignored build directories or `artifacts/rust/`. Reproduce the checks using
[README.md](README.md). The phase 1 parity audit is still required before adoption.

## Phase 3: evaluated preparation

` scripts/rust test ` passes formatting, Clippy with warnings denied, and 18 Rust
integration tests. Seven preparation tests cover the Android document corpus,
all ten example/shared documents with live registration snapshots, keyed state
retention/removal, template isolation/caller slots, origin-preserving custom
inputs, failed/aborted/superseded candidates, reset, scoped themes and icon limits.

` scripts/rust python-test `, ` scripts/ios rust-test `, and
` scripts/android rust-test ` pass the 43 structural fixtures, portable preflight,
and a staged session update through the generated bindings. Swift additionally
constructs/prepares a session on a background queue. These are host binding tests;
production mobile facades and device renderers have not switched engines.

Preparation returns custom input requests; Rust deliberately does not decode
application-specific inputs. The facade must decode the initial graph before
exposing a session and every candidate before commit. Actions and interaction
execution are the next phase. Geometry policy appears here because evaluated Icon
inputs must be rejected consistently before mounting; native rendering stays local.

## Phase 4: resumable runtime and verifier

Rust formatting/Clippy and 29 integration tests pass (3 CLI, 5 portable, 7
preparation, 10 runtime, 4 structural). Runtime checks cover model-before-handler,
transparent template forwarding, latest/drop/busy, block locals/catch/finally and
return, safe cancellation cleanup, timeout, removed instances, replacement,
close/attachment ownership, command lookup after graph acknowledgement, host
write effects, and retained script state after a failed render. Native callback
and decoding time is excluded while a script waits at a preparation checkpoint.

Generated Python/Swift/Kotlin host tests pass; Python exercises a yielded host
call, graph acknowledgement, one completion and stale completion rejection.
Four shared runtime traces also pass existing Android/Swift native core tests
(50 Android tests; 27 Swift core plus one UIKit contract test).

`python3 rust/tests/chat_parity.py` compares the real Rust CLI and existing Swift
verifier on eight traces: the five backend fixtures assembled from their shared
sources plus output and error regressions. Observable graphs/text/control/image
lists, calls and outputs match. Custom Map decoding is deliberately deferred in
Rust according to the agreed server scope; native clients retain their checks.
Portable documents requiring live host values report preflight coverage rather
than falsely rejecting unavailable evaluated inputs.

This phase has no production mobile engine switch or real host action execution.
Native executors, distribution artifacts and backend selection are phase 5.
