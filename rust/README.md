# Shared Rust core

The architecture and migration proposal is in [docs/design/rust-sharing-plan.md](../docs/design/rust-sharing-plan.md).
Phases 0–6 implement portable parsing/preflight, evaluated graph preparation and a
resumable logical runtime. Swift/Kotlin/Python bindings expose internal session
operations. Native renderers, custom decoders and host executors remain local.
The native facades and backend now use Rust. See [DISTRIBUTION.md](DISTRIBUTION.md)
for maintainer packaging and consumption without Rust.

```sh
scripts/rust build
rust/target/debug/relo validate document.json
cat screens.ndjson | rust/target/debug/relo validate --json-lines -
rust/target/debug/relo verify chat-request.json
```

`validate` runs portable syntax and evaluated built-in checks, discovers native
requirements, and always reports `complete: false`. Documents needing live host
binding values receive preflight coverage with evaluated checks explicitly
deferred. Custom native payload decoding stays on clients. `verify` executes
mocked chat behavior; it reports custom decoding as deferred when applicable.
The original `relo-validate` remains a structural-only compatibility experiment.
Both commands read bounded UTF-8, emit JSON on stdout, and return 0 for passing
checks, 1 for invalid input, or 2 for usage/I/O failures. NDJSON adds a zero-based
`index` to each independent report; it stops after an oversized record.

The session adapter accepts an initial graph only after native decoding. For each
turn it decodes a returned candidate, commits its token, applies the graph, and
processes subsequent turns before executing effects outside Rust locks. Abort a
rejected graph and process the returned continuation/errors; script state writes
remain accepted while the last coherent graph is retained. External data updates
and replacements are transactional. Execute each effect once and return one
completion; cancelled/stale IDs cannot resume. Schedule the advertised timeout.
Call internal `shutdown` when closing a native session (`close` is reserved by
UniFFI's generated Kotlin object lifetime API).

Run `python3 rust/tests/chat_parity.py` after `scripts/rust build` and
`scripts/ios chat-validator` to compare existing shared backend fixture traces
against the actual Swift verifier. No templates are copied into Rust.

## Local setup

From the repository root:

```sh
scripts/setup-rust
scripts/rust doctor
scripts/rust test
scripts/rust python-test
scripts/ios rust-test
scripts/android rust-test
scripts/ios rust-build
scripts/android rust-build
```

Rust 1.99.0, rustfmt, Clippy, cargo-ndk 4.1.2, and all seven mobile targets
are installed on this computer. `rust/rust-toolchain.toml` pins the compiler;
`Cargo.lock` pins dependencies, including UniFFI 0.32.2. Scripts select that
toolchain even if the shell's global default differs. Only shared-core maintainers
need these tools. SDK consumers use the prebuilt artifacts described in DISTRIBUTION.md.

Apple cross-compilation uses the existing `/Applications/Xcode.app` through
`scripts/ios`, without changing the computer's global `xcode-select` setting.
Rust builds set `IPHONEOS_DEPLOYMENT_TARGET=16.0`.

Android cross-compilation uses the existing workspace SDK and JDK through
`scripts/android`. NDK 28.2.13676358 is installed at
`.android-dev/sdk/ndk/28.2.13676358`. To reproduce its installation:

```sh
ANDROID_HOME="$PWD/.android-dev/sdk" \
JAVA_HOME="$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home" \
  .android-dev/sdk/cmdline-tools/19.0/bin/sdkmanager \
  --sdk_root="$PWD/.android-dev/sdk" --install 'ndk;28.2.13676358'
```

The SDK manager can prompt for its license. `scripts/setup-rust` does not install
Xcode or the Android SDK/NDK. Android builds target API 24. The Kotlin binding
smoke check uses JDK 17/JVM target 11 and JNA on the host JVM; it is not an
Android device test or a published AAR integration test.

## Motion integration

Motion grammar and sampling are canonical Rust. UIKit imports the motion C exports
from the same `ReloRustInternalFFI` XCFramework as the document engine; Android uses
the JNI library staged by `scripts/motion android`. `scripts/motion apple` delegates
to `scripts/package-rust-apple`. Native adapters own frame scheduling, platform
measurements, presentation state, and painting. Motion has no native solver fallback.

## Interfaces and verification

Use `relo validate` and `relo verify` as shown above for the portable validator and
headless runtime. The original `relo-validate` command remains an explicitly
structural-only compatibility interface.

Generated Python bindings and their matching library live under
`artifacts/rust/bindings/python`; redistributable wheels are built with
`scripts/package-rust-python`. See [DISTRIBUTION.md](DISTRIBUTION.md).

The long-term contract is covered by `fixtures/core-parity.json`,
`fixtures/builtin-contracts.json`, `fixtures/runtime-traces.json`,
`fixtures/layout-parity.json`, and `fixtures/motion/contract.json`. Rust tests and
native facade tests consume those expected results; native renderer suites exercise
editing, measurements, lifecycle, custom decoding, and interrupted motion.
Swift strict JSON decoding consumes typed values from Rust, including ordered object
keys that preserve Unicode-scalar identity. No native language/document engine,
style/icon/theme policy copy, native flex oracle, or legacy core selector remains.

Rust owns motion grammar and sampling. Native adapters resolve colors/measurements,
manage presentation state, schedule frames, and paint samples. See
[the motion contract](../docs/design/relo-ui-motion-design.md) and [shared layout policy](LAYOUT.md).

Build output stays under ignored `rust/target/`, `.android-dev/`, and `artifacts/`. Bindings and native libraries must be regenerated together after
an internal API change; SDKs, caches, credentials, and build artifacts stay out of Git.
