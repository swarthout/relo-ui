# Open source release audit

Audited 22 November 2026. The starting point was private GitHub `main` at
`2724610`. Registry checks were read-only. Package registrations and public
distribution require a separate release decision.

For current package availability and installation, see the
[SDK installation guide](../../website/docs/getting-started.mdx).

## Credentials and repository history

- Gitleaks 8.30.1 reported zero findings in the tracked checkout and the
  patch history of the local refs and a mirror of the GitHub branches and PR
  refs. Filename and path checks also
  covered credential files, signing material, and absolute developer home
  paths. The local provider environment file is ignored.
- The documentation build now takes its canonical URL from `RELO_DOCS_URL`.
  The deployment identity belongs in ignored local configuration or the host
  environment. The Apple screenshot helper resolves Python through `PATH` or
  `RELO_PYTHON`. Repository and source links use the canonical GitHub path.
  Update them if the project moves to a different owner.
- Existing history contains a personal email in commit metadata and in
  committer records, the old website deployment identity, and 21 removed
  reference screenshots from third-party apps. For a public source release,
  choose a clean source export or define and verify a sanitized set of
  public refs. Include old Git objects, PR refs, and existing clones in that
  review. Preserve the license and third-party notices in a source export.

## Security, defects, and API coverage

- The web and documentation npm workspaces were updated until both npm audits
  reported zero known vulnerabilities. The backend's resolved Python
  environment passed `pip-audit`. OSV returned zero advisories for 116 resolved
  Maven runtime versions. The Rust lockfile now uses rustix 1.1.6.
  The Rust advisory for unmaintained `basic-toml` remains in the optional
  UniFFI binding generator's dependency graph. The Android motion bridge now
  validates row indices without overflowing the bounds check on 32-bit targets.
- Cross-site form media types, incomplete bodies, nonfinite numbers, and idle
  reads are rejected or bounded by the demo HTTP transport. Keep the demo
  within a development trust boundary. A public backend would need its own
  authentication, session ownership, HTTPS, and provider cost controls.
  The [delivery guide](../../website/docs/integration/delivery.mdx) describes
  host responsibilities. Bandit flagged XML parser call sites. Those sites
  read project-owned files or parse inputs after the existing size and
  DTD/entity checks on the assistant and component import paths.
- The active package guides, public API references, and matching tests were
  checked against the source. The browser, Android and Swift host references
  now cover registration, renderer ownership, optional host capabilities,
  and relevant lifecycle behavior. The [distribution guide](../../rust/DISTRIBUTION.md)
  covers the Python and CLI entry points. The [backend guide](../../backend/README.md)
  covers the example HTTP surface. Low-level Rust and generated UniFFI bridge
  types belong to the implementation.
- The original website and platform plans are design records. Use the
  [documentation index](../README.md) for current setup and API references.
  Browser test assertions now follow painted input strokes and continuous
  slider thumb motion. Apple archives now include the documentation inputs needed
  by the bundled Swift tests. The Android SDK archive build publishes the
  Components AAR to its local Maven repository.

## Licensing

[Relo UI's original source](../../LICENSE) uses Apache-2.0. The
[project notice](../../NOTICE) identifies its copyright holder. The
[third-party notices](../../THIRD_PARTY_NOTICES.md) record retained licenses
and asset provenance. Inspect the contents of each final archive or tarball
before publishing. That includes build-specific Cargo and Rust standard
library notices, MPL-2.0 UniFFI source locations, and attribution for any
additional media supplied to a documentation host.

## Publication names

A 404 from a public index means it has no visible listing at that coordinate.
An account may still need to prove ownership or discover a reservation.

| Channel | Names checked | Result |
| --- | --- | --- |
| npm | `@relo-ui/web`, `@relo-ui/react`, `@relo-ui/components` | All package lookups returned 404. Confirm ownership or claim the `relo-ui` organization scope in an authenticated npm account. [npm organization scopes](https://docs.npmjs.com/creating-an-organization/) |
| PyPI | `relo-core`, `relo-ui-components` | Both returned 404. PyPI may reserve or reject names without a public listing. [PyPI naming policy](https://docs.pypi.org/project-management/choosing-a-name/) |
| Maven Central | `relo-core`, `relo-views`, `relo-ui`, `relo-ui-components`, `relo-rust`, `relo-rust-android`, and prospective `relo-compose` | All returned 404 under `com.relo_ui`, `com.relo-ui`, and `io.github.swarthout`. The local Maven group is `com.relo_ui`. Verify a publishable group in the Central Portal. Use `com.relo-ui` only if the matching domain can be verified. The account-linked group `io.github.swarthout` is a candidate and would leave Kotlin source namespaces intact. `relo-compose` currently has no library publication. [Central namespace verification](https://central.sonatype.org/register/namespace/) |
| Swift Package Index | Repository `swarthout/relo-ui` and local products `ReloCore`, `ReloUIKit`, `ReloUI`, `ReloSwiftUI`, `ReloUIComponents` | No listing for this repository. Product names are resolved in package context. Index submission needs a public, buildable repository with a root manifest. The monorepo currently uses local manifests under `ios/` and `components/` and stages private prebuilts. [Index requirements](https://swiftpackageindex.com/add-a-package) |
| crates.io | `relo-core`, `relo-ffi`, `relo-cli`, `relo-motion`, `relo-wasm`, `relo-presentation` | All returned 404 in the sparse index. The Cargo workspace has publishing disabled and ships through SDK artifacts. |

## Local verification

- Backend tests passed with 53 cases, including deterministic assistant coverage.
  Rust workspace tests, formatting and lint, and installed-wheel consumer tests
  passed on the Mac. Repaired manylinux wheels passed their installed consumer
  checks in local arm64 and x86_64 containers. Linux arm64 also passed the Rust
  workspace and backend checks. The packaging checks inspected the actual
  archives and their embedded notices.
- Android unit tests, lint, the local Maven consumer, and two API 36 emulator
  smoke tests passed. A stripped release smoke test also passed on API 24.
  The Android release APK passed the 16 KB ELF
  and ZIP alignment checks. The Apple package and packaged consumer each passed
  47 Swift tests. The Swift Components suite passed nine tests, and iOS
  simulator smoke tests passed.
- The first broad native example runs encountered evaluation-budget and simulator
  lifecycle failures. Local follow-up verified Android settings save, map
  navigation and destination restoration on API 36, plus iOS photo paging,
  the Components dialog and map overlay geometry. All 54 UIKit integration
  tests passed. Android padded collapse, UIKit measured expansion and UIKit
  component alignment also passed in isolation.
- The motion demo also exposed a separate invalid negative measurement
  proposal while collapsing a container with padding. The shared layout
  engine clamps those proposals before calling the host. The Rust regression,
  UIKit motion demo, and UIKit padded-collapse tests passed with the fix.
- The local browser run passed 308 of 309 checks. The remaining Firefox check
  hit the evaluation budget under load and passed all three isolated reruns.
  The packed ESM, Vite/React and Astro consumers passed. The site build,
  browser walkthrough, and native Rust validation of all 46
  focused documentation examples passed. Live provider calls and physical
  device performance were outside this local run.

## Remaining release decisions

- Choose which history is suitable for public distribution, including the
  personal commit metadata and the historical third-party screenshots.
- Verify publisher accounts and final coordinates before changing any package
  metadata for publication. Select an Apple distribution URL, artifact layout,
  and version tag.
- Recheck dependency advisories and packaged notices on the exact release
  revision. Validate every advertised binary target. See the
  [coverage limits](../testing/README.md) for physical devices and older OS
  versions.
