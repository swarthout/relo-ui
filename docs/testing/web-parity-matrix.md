# Web implementation coverage

This ledger describes implemented checks, not a claim of full native parity.
Android remains the parity baseline. Web uses the production Rust engine through
`relo-wasm`; there is no JavaScript interpreter or layout-solver fallback.

| Area | Current implementation | Evidence |
| --- | --- | --- |
| Envelope, parsing, preparation, scripts | Rust Wasm bridge | Browser counter, async/latest cancellation and strict JSON test |
| Internal handles/tokens | Explicit Wasm lifetime; u64 IDs transported as strings | Rust token boundary test; browser effect IDs |
| Monotonic timing | web-time on Wasm; std Instant unchanged elsewhere | Browser evaluation and async completion |
| Flex geometry | Rust measure/finish exports with browser measurements | All authored layout fixtures across browser projects; wrapping/nested-scroll spike |
| React custom control | Optional public React adapter plus spike harness | Controlled Rating input, parent context and Strict Mode tests |
| Public SDK and renderer | Core/DOM facade, typed registrations and Rust-based layout | SDK browser suite: unchanged native settings, synchronous models, rejected graphs, cancellation, bindings, JSON, IME and attachment lifecycle |
| React public API and packaging | Optional hooks, DOM host, portals and one imperative adapter root per surface | Strict Mode/route/context/controlled-value browser tests, inferred API types, packed bare ESM and Vite/React consumers, server-safe imports |
| Playground | Static exports, XML/data editors, opaque sandbox, environment controls, logs and download | Browser edits/recovery/reset/message filtering; shared settings/components; built static deployment with CSP/CORS |
| Broader rendering/motion/components | All 28 built-in contracts; windowed List, paging, selection, modal presentation, gestures, rich text, split and scrollbar; shared Rust motion; Components services/OTP/timer | 64 Chromium/WebKit checks: controlled choices, keyboard ranges, retained popup drafts, list drafts/window bounds, paging, split/link/drag intents, retarget/off and retained-size reflow; shared gallery OTP/dialog, local reference-app assets, native service expectations and shared expression/motion/runtime corpora |
| Controls and appearance | Visible labels/errors, compact editors, selection preservation, host/XML theme layering, vector symbols, shared-track dual ranges, vertical dividers, expanded touch targets | Three-engine control tests; touch-enabled contexts exercise compact buttons/editors and Toggle targets |
| Presentations | Controlled sheet drag/keyboard detents, top-layer anchored popups, collision flipping/clamping and viewport/scroll repositioning, keyboard trapping/restored focus | Three-engine pointer, keyboard, clipping-ancestor and accessibility tests |
| Lists and scroll | Bounded variable-height windows, keyed anchoring across edits/prepend, browser snap paging with logical RTL indices | List draft/window tests, variable-height anchor test, LTR/RTL paging tests |
| Retained motion and text | Same-instance show/Popup reversal, fixed lifecycle size endpoints, live reflow, bounded stable text crossfades with shared Rust sampling | Retained editor identity and reversal tests, fixed endpoint tests, text layout/cleanup test; shared presence/layout/transforms examples |
| Images | Replaceable host loader; bounded streaming fetch, raster decode targets, cache, timeout/concurrency; visibility cancellation and late-resource release | Cache/remount, stable allocation, bounded failure, hidden/disposed cancellation and late resource tests |
| Accessibility and diagnostics | Table indices/header relationships, focused validation announcements, modal keyboard ownership, original XML attribute spans for prop failures | Axe WCAG A/AA form/range/table/modal checks, keyboard tests, transactional decoder test and Rust exact source-slice assertions |
| Release/browser/performance hardening | Three-engine Linux CI; packed Astro client island; bounded caches and lifecycle; download/startup/input/layout-work/frame/scroll measurements | Local Chromium/Firefox/WebKit suites and packed consumers; Swift and Kotlin bindings each 43 cases; see release checks for measurements and device/screen-reader gates |

Run `scripts/web test` for configured Chromium, Firefox and WebKit engine tests.
Record tested versions and measurements in the release phase. Automated WebKit
does not replace physical Safari/mobile or screen-reader verification.

Phase-0 local verification (16 October 2026): six tests passed across Chromium
156 and WebKit 27.2, including all ten authored layout fixtures. The installed
Firefox 157 runner exits before test startup with `Could not find profile folder`;
Firefox coverage is configured but unverified on this host. Initial optimized
Wasm is 2,430,077 bytes (724,646 gzip bytes), before release size tuning. These
are development measurements, not a mobile performance guarantee.

Phase-4 local verification: 64 browser tests passed on Chromium 156 and WebKit
27.2. Full Rust format/clippy/workspace tests and packed ESM/Vite React consumers
passed. The gallery and reference examples are shared exports; passing these
checks does not certify every reference-app interaction or native presentation
detail. Firefox still fails during runner startup on this host.

See [release checks](web-release.md) for reproduction, browser versions, regression
ceilings, measurements, framework compatibility and the upgrade policy. The CI
workflow is configured; a green hosted CI run is separate from local evidence.

Phase-5 local verification: 76 Chromium/WebKit tests passed, including selected
Airbnb favorite/navigation and Steam navigation interactions, the exported motion
example, label relationships, nested keyboard activation, direct disposal and
inert exit presentation. Rust workspace checks and 43-case Swift/Kotlin binding
regressions passed. Firefox startup was retried and remains unavailable locally.

Control parity follow-up: 132 tests passed across Chromium 156, Firefox 157 and
WebKit 27.2. Firefox was reinstalled and now runs with isolated automation app data
on macOS 27; no access to the user's browser profile is required. Added visible
editor labels/errors and compact presentation, selection-preserving external text,
host appearance overrides, vector named symbols, shared-track dual ranges,
vertical dividers, controlled sheet drag/keyboard detents, anchored top-layer
presentation with scroll repositioning, and table indices/header relationships.

Lifecycle parity follow-up: 177 checks passed across Chromium 156, Firefox 157
and WebKit 27.2 (59 each). Added bounded/custom image loading, cancellation/cache
ownership and placeholder suppression; variable-height list anchors; RTL snap
paging; retained show/Popup reversal; fixed lifecycle size endpoints; bounded
stable text crossfades; original XML prop spans; large-text and touch checks; Axe
form/range/table/modal checks and keyboard focus restoration. The same shared
presence/layout examples preserve drafts in all three engines. Unchanged text
nodes survive pressed-state refreshes, avoiding lost WebKit clicks. Actual layout
execution p95 was 2 ms in each engine; frame scheduling is reported separately.
Packed ESM/React/Astro consumers, Rust workspace checks and 43-case Swift/Kotlin
binding regressions passed. Browser/platform differences and outstanding real
device/screen-reader certification are explicit in the release checks.
