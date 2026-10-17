# Web SDK release checks

The web packages are experimental, unpublished `0.1.0` artifacts. This document
separates automated regression evidence from public release requirements. Android
remains the parity baseline; the browser coverage ledger records actual evidence.

## Reproduce the checks

Use Node 24.10.0/npm 11.6.1, Python 3.12 or newer, and the repository's Rust 1.99.0
with wasm-bindgen-cli 0.2.129. Install Node with your usual version manager; SDK
applications do not need these maintainer tools. From the repository root:

```sh
# Install the pinned Rust toolchain via rust/rust-toolchain.toml.
(cd rust && rustup show && rustup target add wasm32-unknown-unknown)
cargo install --locked wasm-bindgen-cli --version 0.2.129
scripts/web doctor
scripts/web install
scripts/web browsers --with-deps
scripts/web playground
scripts/web typecheck
scripts/web format-check
scripts/web sizes
scripts/web test
scripts/web package
scripts/rust test
```

`playground` builds matching Wasm, ESM/declarations, shared exports and static
assets. Run it before tests or packaging. `package` installs actual tarballs in
an isolated consumer and tests bare ESM, Vite 8.3.4/React 19.3.1, and an Astro
5.13.5/@astrojs/react 4.3.0 server-rendered shell with a hydrated client island.
Imports are server-safe; creating documents/sessions waits for browser runtime
initialization. This check does not implement server rendering of Relo content.
The fixture explicitly bundles the Astro React renderer for SSR because its
framework dependencies are installed in the fixture's parent directory.

The Browser SDK workflow runs Chromium, Firefox and WebKit on Ubuntu 24.04 and
uploads reports, failure traces/screenshots, tarballs and measurements. Local
runs use one worker so browser timing and Rust's existing wall-clock evaluation
budget do not compete with other test workers. Do not relax shared engine limits
to make examples pass. Do not run multiple suites that share `web/test-results`
at once. Native checks remain in the shared Rust workflow; a protocol change
also requires `scripts/ios rust-test` and `scripts/android rust-test`, sequentially
because both regenerate the shared bindings.

## Browser evidence and remaining release gates

| Environment | Automated evidence | Public release status |
| --- | --- | --- |
| Chromium 156.0.8078.4, macOS arm64 | Local integration, package and desktop measurement runs | Desktop development baseline |
| WebKit 27.2, macOS arm64 | Local integration and desktop measurement runs | Engine baseline; not physical Safari certification |
| Firefox 157.0, macOS arm64 | 44 control-parity follow-up tests pass using isolated automation app data | Desktop development baseline; Linux CI configured |
| Physical Safari/iOS and Android Chrome | Not run in this environment | Required before claiming mobile support |
| VoiceOver/Safari, NVDA/Firefox or Chrome | Not run in this environment | Required before claiming assistive-technology parity |

Record exact browser/OS/device versions for each release. Before public release,
verify keyboard reading/focus order, names/validation/live regions, nested controls,
selection navigation, popup trapping/restoration and dismissal, reduced motion,
200% zoom/reflow, RTL paging, touch drag/range controls, real IME composition,
autofill/password behavior and background/resume timers. Repeat inside the opaque
playground frame with deployed CSP/CORS and a non-root asset base. Record failures
in the coverage ledger; a passing headless engine does not clear these gates.

Built-in contract registration does not certify complete native visual or platform
behavior. Current differences include browser-native fonts/control chrome/Intl
labels, estimated list row heights before measurement, browser-managed image
loading, and browser-specific popup/gesture behavior. In particular, audit anchored
popups in transformed/clipped ancestors and list anchoring with variable-height
rows before advertising those combinations. Custom prop decoder failures are
transactional but do not yet include XML attribute source spans. XML/data previews
have no general network or user-code bridge. Native minimum touch-target and
visible input-label conventions require device/accessibility review before a
parity claim.

Firefox startup is fixed in the control-parity follow-up. On macOS the test
configuration gives Firefox an ignored app-data directory using `CFFIXED_USER_HOME`,
leaving the user's browser data untouched. This addresses
[Playwright issue 42768](https://github.com/microsoft/playwright/issues/42768).

## Measurements and budgets

`scripts/web sizes` writes raw/gzip byte counts to `artifacts/web/metrics/sizes.json`.
ESM modules are compressed separately; playground JS includes its SDK and bundled
validators/services. These are separate reports, not additive costs. The editor
shell's own entry chunk is reported separately. No editor dependency enters the
base SDK package. `package` records fresh-realm local HTTP SDK/Wasm readiness and
compile/mount time, Wasm memory and batched motion crossing cost. Browser tests
attach synchronous typing, layout-motion frame timing, two-frame list-scroll
latency, mounted-node bounds and repeated lifecycle cleanup metrics to their JSON
and HTML reports. Local HTTP timings exclude real network latency and are not
mobile claims.

Desktop CI regression ceilings are gzip Wasm 900,000 bytes, SDK ESM 150,000 bytes,
complete playground JS 200,000 bytes, packed SDK/Wasm readiness 5,000 ms,
compile/mount 1,000 ms, 100 motion samples of 256 rows in 250 ms, initial Wasm
memory at most 128 MiB, typing p95 250 ms, layout-motion frame p95 250 ms,
list-scroll two-frame p95 500 ms, fewer
than 130 mounted nodes in the 100-row scenario, and zero remaining surfaces after
50 create/mount/dispose/close cycles. These deliberately broad ceilings catch
regressions; they are not an interactive product target. Mobile download/startup,
typing and smooth-scroll budgets remain unset until measured on representative
hardware, as specified in the implementation plan. Record cold and warm runs,
CPU/network settings and raw results before setting those budgets.

## Local development baseline

Measured on macOS arm64 with the pinned tools above, headless engines and local
HTTP assets. Browser timing samples are the bounded scenarios in the test suite,
not a statistically representative mobile benchmark.

| Metric | Chromium 156 | WebKit 27.2 |
| --- | ---: | ---: |
| Synchronous input p95 | 0.7 ms | 2 ms |
| List two-frame scroll p95 | 264.7 ms | 40 ms |
| Layout-motion frame p95 | 141.6 ms | 29 ms |
| Maximum mounted list nodes | 22 | 22 |
| Surfaces after 50 disposal cycles | 0 | 0 |

The packed Chromium consumer measured 30.4 ms for local HTTP SDK/Wasm readiness,
22.7 ms for compile/mount, 0.6 ms for 100 batches of 256 motion rows, and
1,703,936 bytes of Wasm memory after that scenario.

The Chromium scroll/layout-motion numbers need optimization before a smooth-mobile
claim; broad CI ceilings do not erase these observed costs. Optimized Wasm is
2,438,374 raw / 742,236 gzip bytes. SDK ESM is 163,949 raw / 37,403 gzip bytes;
optional React adapter is 5,636 / 1,708 and Components is 19,064 / 5,427. The editor
entry is 2,972 / 1,311 bytes; complete playground JS including SDK/validators/services
is reported separately by the size tool. Counts exclude framework runtimes and
shared example images unless explicitly stated.

Phase 0's hosted native matrix passed Linux x86-64/arm64, Apple SDK and Android
API 24/35 packaging/device smoke checks. Phase 4's hosted run did not start:
GitHub reported account payment/spending-limit restrictions. The new browser
workflow therefore needs a hosted run once that account restriction is resolved.

## Versioning and upgrades

Keep all three packages and their generated Wasm on one version while experimental.
Do not mix glue/Wasm from different builds. Pre-1.0 API changes require migration
notes and passing packed consumers. Runtime validators and shared document format
validation remain authoritative; new renderer features must add evidence to the
ledger. A browser or framework compatibility claim requires a pinned passing
consumer. Updating Rust/wasm-bindgen requires regenerating glue, rebuilding Wasm,
and rerunning native and web checks; updating browser/React/Astro/Vite dependencies
requires a lockfile update and the full browser/package suite. Public publishing,
license selection, support minima and mobile/accessibility sign-off are separate
release decisions; these implementation PRs do not publish, merge or deploy.
