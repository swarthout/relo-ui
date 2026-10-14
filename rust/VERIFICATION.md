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

## Phase 5: native facades and prebuilt adoption

The Rust-backed default facade passes 53 Android core tests and 30 Swift core
plus the host UIKit contract. Native View/Compose examples and UIKit smoke apps
build and run. The selected Android View/fragment/flex/component/image integration
suite passes 26 instrumentation tests on API 36 arm64; the complete selected
UIKit integration target passes 20 simulator tests. Custom decoder rejection
retains graph/data/native objects, renderer-triggered updates are deferred until
candidate acknowledgement, and a noncooperative Kotlin host times out exactly once.

A packaged Apple SDK builds/tests with Cargo absent from PATH. A standalone JVM
consumer declares only the published public `relo-core` Maven artifact and loads
its transitive prebuilt library. A fresh Python 3.12 environment installs the
macOS arm64 wheel without dependencies and passes evaluation/portable/custom
coverage and four runtime traces. The shared backend passes 52 tests through each
of the CLI and installed Python modes.

[Linux baseline CI](https://github.com/swarthout/relo-ui/actions/runs/37887025134)
passes Rust/generated Python, actual manylinux_2_28 wheel repair/installation and
both backend modes on x86_64 and arm64. Subsequent CI adds the enforced Python
checksum mismatch test, packaged Apple consumer, and Android API 24/16 KB release
instrumentation; those jobs must be green before release. Local 64-bit ELF headers
for Rust and JNA and the R8 APK's ZIP alignment pass 16 KB checks. The local API 36
emulator uses 4 KB pages; alignment alone does not establish a 16 KB runtime pass.

`test-uniffi-mismatch` passes after explicitly enabling the Python generator's
commented checksum initialization. Swift/Kotlin retain generated checks. Static
Apple libraries include macOS arm64/x86_64 and all three iOS targets. Android
libraries cover four ABIs; executing every ABI/older physical device is not
claimed. Review archives and versioned CI artifacts are implemented; public
registry/release publication is still a release operation after review.

## Phase 6 shared policy and typed geometry

Rust formatting, Clippy and all 32 tests pass. Python checks all 43 binding/CLI
validation cases and all 10 layout cases through both JSON and typed retained-plan
interfaces. Swift release passes 35 tests; Kotlin passes 58 tests. UIKit passes
20 simulator integration tests with shared geometry as the default. The API 36
arm64 emulator passes a real Rust-backed button/state update in the R8-shrunk
release app, and measures its native surface with changing constraints and
full-subtree measurement invalidation. See [LAYOUT.md](LAYOUT.md) for measured
performance and limits; physical-phone p95/frame/memory coverage remains a public
release check rather than an excuse to maintain parallel production engines.

The new API requires regenerating bindings and rebuilding **every** packaged
native library from the same revision; the workflow does that for Apple, Android
and both manylinux server architectures and enforces generated API checksums.
The release CI also exercises API 24 and API 35 16 KiB emulators. Logs/build
outputs remain ignored; CI status is reported separately from local evidence.

## Native engine retirement — 13 October 2026

The cleanup branch incorporates the phase-6 Rust migration and merged motion work.
Kotlin/Swift document, language, validation, logical session, icon/theme/style policy
copies, legacy build selectors, and native flex oracles are removed. Shared expected
fixtures remain. Swift consumes parsed JSON values from Rust with scalar-distinct
keys preserved; native facades retain transactional custom decoding, scheduling,
presentation revisions, and motion attachment/reset behavior. A resumed-action caller
passes document data through explicit template props, following the Android contract.

| Local check | Result |
| --- | --- |
| `scripts/rust test` | Formatting, Clippy with warnings denied, and 47 tests pass |
| Generated Python/Swift/Kotlin bindings | All 43 structural cases and shared typed-layout checks pass |
| Swift core | 45 tests pass; unchanged-subtree, transaction, Unicode, current-prop and motion regressions included |
| Android core/SDK units | 61 core tests and SDK unit builds pass using the packaged release library |
| UIKit simulator | 46 integration tests, two motion demo tests and four offline animation-studio UI tests pass |
| Android API 36 emulator | 31 selected renderer/lifecycle tests and the focused R8 release smoke test pass |
| Android package inspection | All four Rust/JNA ABI entries present; 64-bit document/motion libraries stripped with dynamic exports retained; ELF and APK ZIP alignment pass 16 KB checks |
| Packaged SDK consumers | Apple package tests pass with Cargo absent from PATH; published JVM artifact loads document and JNI motion libraries transitively |
| Backend/verifiers | 52 backend tests pass in each Rust CLI and installed Python-wheel mode (four skipped); eight Swift-facade/CLI traces match |
| Internal ABI mismatch | Generated Python binding rejects an intentionally incompatible library |
| Source audit | No native parser/evaluator/legacy core selector or policy oracle remains; shell syntax and `git diff --check` pass |

Apple packaging uses one internal XCFramework for document and motion exports to
avoid duplicate SwiftPM module-map outputs. Android's private native AAR packages
the document and JNI motion libraries once, and JVM resources include motion for
standalone consumers. Outputs/logs stay in ignored build directories and `artifacts/`.
These local runs do not claim Linux CI, API 24/16 KB emulator execution, public
publication, or physical-device performance; those remain distribution/release gates.
