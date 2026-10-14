# Shared Rust core

The architecture and migration proposal is in [rust-sharing-plan.md](../rust-sharing-plan.md).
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
need these tools. SDK consumers will receive prebuilt artifacts after migration.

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

## Unix interface

```sh
scripts/rust build
rust/target/debug/relo-validate fixtures/horizontal-paging.json
cat fixtures/horizontal-paging.json | rust/target/debug/relo-validate -
printf '<Column><Text text="Hello"/></Column>' | rust/target/debug/relo-validate --xml
```

One UTF-8 input produces one JSON report and a newline on stdout. JSON envelopes
are the default; `--xml` explicitly selects bare XML. Exit status is 0 when the
limited checks pass, 1 on validation failure, and 2 on usage, encoding, or I/O
failure. Logs/usage errors go to stderr. There is no protocol auto-detection,
repair, HTTP server, or NDJSON streaming mode in the proof of concept.

## Python interface

```sh
scripts/rust bindings
PYTHONPATH="$PWD/artifacts/rust/bindings/python" python3 - <<'PY'
import relo_ffi
import json
report = relo_ffi.validate_document(json.dumps({"source": '<Text text="Hello"/>'}))
print(report.valid, report.scope, report.complete)
PY
```

`validate_source(xml)` checks explicit bare XML. Generated Python bindings and
the host dynamic library sit together under `artifacts/rust/bindings/python`.
They are a development output, not a redistributable Python wheel yet.

## What is tested

The shared corpus in `fixtures/rust-core/validation.json` covers format/data
defaults, removed fields, Unicode-distinct keys, nested/escaped duplicate keys,
malformed JSON/XML, definitions/root ordering, DTD/entities, and inline text.
Rust tests also cover byte/depth/node limits, redacted diagnostics, ten existing
example documents, CLI files/stdin, exit codes, and UTF-8 errors. Python compares
the full report against the CLI for every corpus case; Swift and Kotlin invoke
the generated UniFFI bindings on the same corpus.

The proof of concept deliberately omits expression/script parsers, class/prop
contracts, reachability/cycles, component prop-default syntax, and session
execution. Unknown component names and invalid expressions can therefore pass
its limited checks. A fixture makes that limitation explicit. Namespaced XML is
rejected by this experiment and needs an Android parity decision before migration.
Its separate 50,000 XML allocation-node guard includes comments/text and is not
yet part of the portable contract. JSON numbers are converted to finite binary64;
full numeric grammar and evaluation parity remain future work.

Build output stays in ignored `rust/target/`, `.android-dev/`, and `artifacts/`.
Keep generated bindings out of source control; keep the lockfile in source
control. No existing production API or validator is switched to Rust here.

Shared primitive policy and experimental batched geometry are described in [LAYOUT.md](LAYOUT.md).
