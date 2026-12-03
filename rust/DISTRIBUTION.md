# Shared-core SDK distribution

Application code still uses `ReloCore`/`RemoteSession` in Swift and
`com.relo_ui.core` in Kotlin. Custom input decoders, host closures, native binding
objects and renderer adapters remain native. UniFFI ownership/effect IDs and Rust
build commands are internal. Native SDK and wheel consumers do not need Cargo.

## Install published packages

- iOS apps add the [versioned Swift package](../ios/README.md#install).
- Android apps use [Maven Central](../website/docs/integration/android.mdx#install).
- Web apps [install from npm](../web/README.md#install).
- Python applications install the [core wheel from PyPI](https://pypi.org/project/relo-core/0.1.0rc1/).

```sh
python3 -m pip install relo-core==0.1.0rc1
```

## Build and package the shared core

Maintainers build the pinned core before packaging:

```sh
scripts/package-rust-apple
scripts/package-rust-android
scripts/android package
scripts/package-rust-python
scripts/rust-license-inventory
scripts/package-rust-sdk apple
scripts/package-rust-sdk android
scripts/package-rust-sdk server
```

Archives under `artifacts/rust/sdk` contain SHA-256 manifests, source revision,
core/document/UniFFI versions, Apache-2.0 project notices, and dependency license
inventories. The inventory records versioned source archives for bundled
dependencies, including MPL-2.0 UniFFI. Apple archives
include a complete Swift package with generated private sources and XCFramework
(device arm64, simulator arm64/x86_64, macOS arm64/x86_64). Add its extracted
`ReloUI` folder as a local package; consume the existing public products. Source
checkouts are maintainer builds and require staging these ignored prebuilts first.
For SwiftPM releases, run `scripts/package-swiftpm`. It builds the two binary
targets and writes ZIPs and SwiftPM checksums under `artifacts/ios/swiftpm/`.
Update the root `Package.swift` with the release tag and both checksums. Attach
the unchanged ZIPs to the matching GitHub release. The root package includes
`ReloUIComponents` alongside the core, UIKit and hosting products.

Android archives contain a Maven repository. Add its extracted `maven` directory
as a repository and retain existing public artifact dependencies.
Use `relo-ui-components` if the host registers the shared Components services.
`relo-core`
transitively obtains JVM bindings/JNA; `relo-views` obtains the private native AAR.
The AAR contains the document and motion libraries for all four advertised ABIs
and consumer shrinking rules. Host JVM resources include the JNI motion library. Full CI
archives also merge Linux x86_64/arm64 and Mac arm64/x86_64 JVM libraries from the
same workflow revision. Local single-host builds include only staged host libraries.
Android Maven coordinates use `com.relo-ui`. Local builds default to `0.1.0-dev`.
Use `scripts/android package -PreloReleaseVersion=<version>` to stage all Android
artifacts with one release version.

Python users install a matching platform wheel with pip (Python 3.10+). Import
`relo_core` for `validate`, `verify` and `evaluate`; raw generated APIs are private.
Linux wheels are built and installed in actual manylinux_2_28 x86_64/arm64
containers; macOS arm64 is also tested. CLI users extract `bin/relo`, which accepts
files/stdin and NDJSON. Windows and other platforms are not advertised.

## Python and CLI API

| API | Input and result |
| --- | --- |
| `relo_core.validate(document)` | Accepts a JSON envelope as a mapping or JSON text. Returns a validation report. Read `scope` and `deferred` before interpreting `valid`. |
| `relo_core.verify(request)` | Accepts a mapping or JSON text with `document`, `mocks`, and `steps`. Returns diagnostics, results, and verification evidence without calling live host services. |
| `relo_core.evaluate(source, values=None)` | Evaluates a pure Relo expression against the supplied JSON scope and returns the evaluation report. Numbers use finite binary64 semantics. |
| `relo validate [--xml] [FILE|-]` | Validates a JSON envelope, or raw XML with `--xml`. |
| `relo verify [FILE|-]` | Runs a mocked verification request. |

The CLI reads standard input when the file argument is omitted. Pass
`--json-lines` to validate or verify NDJSON. Reports are written to standard
output. Exit status 0 means every report passed, 1 means validation failed,
and 2 indicates a usage or I/O error.

The backend defaults to `RELO_CHAT_ENGINE=rust-cli`; its binary path defaults to
`artifacts/rust/server/relo` and can be overridden by `RELO_CHAT_VALIDATOR`.
`rust-python` uses an installed wheel. `swift` selects the compatibility verifier.
Install a prebuilt server archive before chat setup; the native app build does not
compile Rust. The existing subprocess timeout remains eight seconds.

`.github/workflows/rust-shared-core.yml` builds revision-named CI artifacts,
checks baseline wheel installation/backend behavior, packaged Apple/JVM consumer
builds, and Android minSdk 24 plus 16 KB release instrumentation. Download
artifacts from one successful workflow run; inspect the manifests and outer
`.sha256` files before distributing. These are review artifacts, not a published
SDK release. Roll back a complete artifact set, never only its dynamic library.

UniFFI checksums remain active. The pinned Python generator emits its checksum
initialization commented out; `scripts/rust bindings` explicitly activates it
and fails if the expected generator marker changes. `scripts/test-uniffi-mismatch`
builds an isolated incompatible library and proves import rejection.

The migration-only Kotlin/Swift core selectors and native policy oracles have been
removed. Every native session delegates portable semantics to Rust. Native tests
exercise the public facades, decoding, scheduling, measurements, and rendering
against the shared expected fixtures.

Compatibility behavior: Swift uses Android boolean/type error semantics
and accepts Android's structural flex wrappers; invalid array indices use
`invalidArguments`. RemoteDocument construction now checks portable syntax and
bounded JSON, so errors can occur at construction rather than session creation.
Native constructor/registration/session APIs and iOS 16/Android 24 baselines stay.
