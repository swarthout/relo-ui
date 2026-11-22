# Web SDK release checks

The web packages are experimental, unpublished `0.1.0` artifacts. This document
separates automated regression evidence from public release requirements. Android
remains the parity baseline; the browser coverage ledger records actual evidence.

## Reproduce the checks

Use Node 24.10.0/npm 11.6.1, Python 3.12 or newer, and the repository's Rust 1.99.0
with wasm-bindgen-cli 0.2.129 and Binaryen 125. Install Node with your usual version manager; SDK
applications do not need these maintainer tools. From the repository root:

```sh
# Install the pinned Rust toolchain via rust/rust-toolchain.toml.
(cd rust && rustup show && rustup target add wasm32-unknown-unknown)
cargo install --locked wasm-bindgen-cli --version 0.2.129
# Install Binaryen 125's platform archive from:
# https://github.com/WebAssembly/binaryen/releases/tag/version_125
# Put its bin directory on PATH, or extract under artifacts/web/toolchain/.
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
assets. The browser-only Cargo profile uses `opt-level="s"`, LTO, one codegen unit
and aborting panics; pinned `wasm-opt -O3` optimizes after wasm-bindgen. Finite token
and SVG scanners replace runtime regex. Native build profiles and serialized
document graph contracts remain unchanged. The [migration release report](shared-renderer-release.md)
records current production bundle and performance measurements.
Run it before tests or packaging. `package` installs actual tarballs in
an isolated consumer and tests bare ESM, Vite 8.3.4/React 19.3.1, and an Astro
7.4.13/@astrojs/react 7.1.9 server-rendered shell with a hydrated client island.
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
| Firefox 157.0, macOS arm64 | Local integration, touch emulation, accessibility and desktop measurement runs using isolated automation app data | Desktop development baseline; Linux CI configured |
| Physical Safari/iOS and Android Chrome | Not run in this environment | Required before claiming mobile support |
| VoiceOver/Safari, NVDA/Firefox or Chrome | Not run in this environment | Required before claiming assistive-technology parity |

Record exact browser/OS/device versions for each release. Before public release,
verify keyboard reading/focus order, names/validation/live regions, nested controls,
selection navigation, popup trapping/restoration and dismissal, reduced motion,
200% zoom/reflow, RTL paging, touch drag/range controls, real IME composition,
autofill/password behavior and background/resume timers. Repeat inside the opaque
playground frame with deployed CSP/CORS and a non-root asset base. Record failures
in the coverage ledger; a passing headless engine does not clear these gates.

The control/lifecycle follow-ups implement the previously identified gaps: visible
editor labels/validation, host theme defaults and vector icons, shared-track ranges,
minimum pointer targets, vertical dividers, controlled sheet detents, anchored
collision/repositioning, variable-height list anchors, LTR/RTL paging, reversible
retained visibility/popup motion, fixed lifecycle size endpoints, stable text-layout
crossfades, bounded/custom image loading, table relationships, validation announcements
and original XML attribute diagnostics. Touch-enabled browser contexts and Axe
WCAG A/AA checks supplement the keyboard/integration tests. Their evidence does
not replace real assistive technology, IME, autofill or device testing.

Reasonable browser differences remain:

- Fonts, control chrome, locale labels and named symbols follow browser/platform
  conventions. Bundled vector symbols preserve semantic names, without matching
  SF Symbols or Android system glyph pixels. Browser rem sizing plus host
  `textScale` replaces native OS font-scale APIs.
- Fetch must obey CORS and CSP. The default image loader omits credentials;
  authenticated services require an explicitly supplied host loader. The browser
  hides redirect hops and controls its HTTP cache, so native redirect-count and
  HTTP disk-cache limits cannot be reproduced. The SDK bounds streamed bytes,
  decoded targets and its own reference-counted memory cache, and rejects unsafe
  final redirects. Browser metadata decoding can allocate internally before a
  source-dimension check; a strict native decoder peak-allocation guarantee is
  unavailable. Default decoding selects the first raster frame and excludes SVG.
- Text crossfades use inert copies of browser-shaped text rather than native
  bitmap captures. They use the shared Rust sampler and the same 150 ms fade,
  64-effect, one-million-pixel capture and four-million-pixel surface ceilings;
  retained DOM complexity is additionally bounded. Over-budget captures use live
  text. Editors and accessibility keep their single live logical instance.

Unmeasured list rows use estimates until mounted, as native virtualized lists do.
Browser snap/scroll and presentation mechanics remain browser-owned; the portable
controlled event, focus, cancellation and state-retention contracts are tested.
The XML/data playground deliberately has only bundled capabilities, as specified
in the plan; it does not expose an arbitrary host-code bridge.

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
attach synchronous typing, actual layout execution, layout-motion frame timing, two-frame list-scroll
latency, mounted-node bounds and repeated lifecycle cleanup metrics to their JSON
and HTML reports. Local HTTP timings exclude real network latency and are not
mobile claims.

Desktop CI regression ceilings are gzip Wasm 900,000 bytes, SDK ESM 150,000 bytes,
complete playground JS 200,000 bytes, packed SDK/Wasm readiness 5,000 ms,
compile/mount 1,000 ms, 100 motion samples of 256 rows in 250 ms, initial Wasm
memory at most 128 MiB, typing p95 250 ms, layout execution p95 16 ms, layout-motion frame p95 250 ms,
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

The earlier parity run passed 177 tests, 59 per engine, including the production
playground, touch contexts and Axe checks. The shared WebKit layout/draft reversal
also passed six consecutive runs. Rust workspace checks and 43-case Swift/Kotlin
binding regressions passed; packed bare ESM, React SPA and Astro island consumers
loaded their packaged Wasm successfully.

These earlier microbenchmarks use a small form, not the Components gallery:

| Metric | Chromium 156 | Firefox 157 | WebKit 27.2 |
| --- | ---: | ---: | ---: |
| Synchronous input p95 | 1 ms | 2 ms | 2 ms |
| Actual layout execution p95 | 2 ms | 2 ms | 2 ms |
| List two-frame scroll p95 | 224 ms | 34 ms | 39 ms |
| Layout-motion frame p95 | 138.9 ms | 19 ms | 26 ms |
| Maximum mounted list nodes | 22 | 22 | 22 |
| Surfaces after 50 disposal cycles | 0 | 0 | 0 |

The packed Chromium consumer measured 32.4 ms for local HTTP SDK/Wasm readiness,
26.2 ms for compile/mount, 0.5 ms for 100 batches of 256 motion rows, and
1,703,936 bytes of Wasm memory after that scenario.

Frame intervals include browser scheduling and must be reported separately from
SDK layout work. A local diagnostic measured Chromium's default headless frames
about 133 ms apart while layout calls took roughly 0.1–1.3 ms. Removing the frame
rate limit in a separate diagnostic changed frame spacing, confirming that frame
intervals alone were insufficient evidence of renderer CPU cost. Regression tests
keep default browser settings and measure layout execution directly; no smooth-mobile
claim follows from these desktop numbers.

### Full-gallery interaction triage

The post-fix suite passed 195 tests (65 per engine), including the production
playground and compressed HTTP delivery. Rust workspace formatting, Clippy and
tests, 43-case Swift and Kotlin binding checks, and packed bare ESM/React/Astro
consumers also passed locally.

The small form missed significant latency in the 279-node shared Components
gallery. On the same macOS arm64 machine, six trusted clicks (checkbox, switch,
checkbox, switch, next month, previous month) with the same profiling setup gave
these Event Timing input-to-next-paint ranges in visible Google Chrome 155 and
Firefox 157 windows. The
baseline SDK and matching original Wasm were built separately from merged main;
both runs used the same unchanged shared gallery and Components services.
This is one bounded comparison,
not a population p95 or a mobile result.

| Interaction | Chrome 155 before | Chrome 155 after | Firefox 157 before | Firefox 157 after |
| --- | ---: | ---: | ---: | ---: |
| Checkbox / switch | 272–296 ms | 56–88 ms | 600–608 ms | 48–56 ms |
| Calendar month buttons | 368 ms | 136–152 ms | 768–816 ms | 136–144 ms |

Input queuing was generally only a few milliseconds; repeated evaluation, copying/serializing
themes, full-tree painting and synchronous browser measurement dominated. The
fix shares immutable Rust documents, environments, slot trees and copy-on-write
themes, avoids repeatedly allocating serialized graph buffers for retained-size
checks, sends each theme once in the internal Wasm transport, shares unchanged
decoded nodes, caches theme expansion, skips unchanged paints and reuses bounded
subtree geometry. Size/spacing motion, changed content/constraints, direction,
fonts and adapter layout requests invalidate the relevant measurements. The
native serialized graph, checkpoints and retained-value limits remain intact.

Reproduce the committed trusted-click regression after building:

```sh
scripts/web test --grep 'trusted gallery'
```

`artifacts/web/metrics/<browser>-gallery.json` and the Playwright attachment contain
each click's input delay, actual engine/renderer work, first/two-RAF scheduling
barriers and Event Timing entries where available. RAF callbacks are not paint
timestamps. The work ceiling covers the full gallery in all three engines;
headless presentation scheduling is reported separately.

The visible-browser comparison avoids Chrome headless frame-pacing artifacts:
headless runs sometimes reported 224–264 ms to paint even after click processing
fell to about 30–62 ms. Engine/renderer work and real presentation timing must be
read together; two-RAF time alone would misdiagnose that delay.

Wasm fell from 2,456,238 raw / 743,685 gzip bytes to 1,225,277 raw / 471,337 gzip /
356,951 Brotli bytes. `scripts/web sizes` reports current ESM, editor, and complete
playground sizes separately and enforces tighter Wasm ceilings. Production preview
HTTP tests negotiate and decompress the actual sidecars, asserting MIME, CORS,
encoding, immutable caching, Vary and transferred Content-Length. Hosting must enable this serving
behavior; a precompressed file alone does not change download bytes. These counts
exclude framework runtimes and shared example images.

Phase 0's hosted native matrix passed Linux x86-64/arm64, Apple SDK and Android
API 24/35 packaging/device smoke checks. Phase 4 and the control-parity hosted runs did not start:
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
