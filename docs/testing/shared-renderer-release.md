# Retained renderer release validation

Measurement checkpoint: 19 October 2026, America/Los_Angeles.

The final migration makes retained Rust layout the production path for DOM,
UIKit and Android. XML, Tailwind-style classes, host registrations and native
controls remain the authoring and rendering interfaces. React remains optional.
The temporary comparison switches are removed.

## Ownership and changes

Rust owns dependency evaluation, immutable logical graphs, generational mount
journals, materialization eligibility, Taffy layout, changed frame delivery,
layout allocation overrides, presence/channel policy and spring sampling.
Adapters submit style sources, native insets and native minimum sizes with the
changed tree in one batch. Rust lowers utilities inside preparation and retains a
bounded class-parser cache; there is no per-node style-resolution round trip.
Production preparation returns only its token. Commit returns only created and
retired addresses; adapters already supplied the styles and structure. Full
replay batches remain inside Rust for reconciliation oracles instead of being
serialized twice and decoded by every host. Native measurement proposals and
metrics cross UniFFI as typed numeric records, preserving definite/min-content/
max-content constraints without a JSON round trip for every leaf callback.
Native tree descriptions also use typed records; only their open-ended primitive
props remain strict JSON. Browser JSON and native records enter the same staging,
style cache and validation path. Native motion requests sizes for its animated
widgets instead of receiving frame JSON for every changed descendant. A requested
size remains available after a settled layout emits an empty delta.

Premeasured natural metrics avoid repeated native calls for unbreakable,
explicitly single-line labels. Calendar labels declare their single-line intent;
wrapped text and custom views retain proposal-based native measurement. Insets,
font changes, hint replacement/removal and constraints remain part of invalidation.
The physical mount packet carries only addresses, materialization and changed/
retired routes; layout styles and content-counter replay commands stay in Rust.

Natural and presented layout retain independent animation caches. With no active
layout override, presented frames reuse a valid natural result; Taffy's pending
invalidations remain intact for the next animated solve. A fresh-layout oracle
checks transitions through content edits, constraint changes and overrides.
Native metric proposals share one bounded numeric store across both paths and
use short generational addresses across bridges. Failed measurements invalidate
both paths and cannot become a retry baseline.

Private route lookup indexes use hash maps to avoid repeated comparisons of long
common prefixes. Ordered state diffs and public metadata remain ordered, and mount
change lists are sorted explicitly. Compiled expressions share immutable ASTs and
cache their exact serialized charges; retained-value and evaluation-budget oracles
preserve existing accounting. Shared-value identity checks avoid walking the same
immutable theme dictionaries. Compact graph transport moves already-built child
JSON into parents instead of serializing descendants again at each ancestor.
Platform adapters own native controls, intrinsic measurements, editing buffers,
accessibility, clocks, scrolling and paint resources. Native collection views
retain their collection indices; the web list uses the Rust height index.
The DOM skips layout for paint-only focus/pressed changes and fixed-size values;
geometry, environment, viewport and synchronous host-size changes still request
layout. Layout-owned child-host resets are established before geometry is cached.

The adapters consume the Rust journal to identify changed and retired routes.
Their private layout keys are compact paths of committed logical generations;
aliases retain the mapping to authored routes. This avoids serializing long
document paths a second time and distinguishes replacement lifetimes. Reverse
identity maps retire caches even after a weak native widget reference expires.
Their accepted node indexes update along changed routes after commit and skip
reused subtrees. Failed custom decoders cannot install a candidate index. Reset
uses the existing compiled document and preserves native controls; replacement
installs a new document lifetime. Custom adapter events from disposed physical
instances cannot dispatch into a later incarnation with the same logical key.

Statically inert layout wrappers retain logical metadata but leave the physical
view hierarchy. Rust composes frames relative to the nearest materialized parent
and propagates flattened ancestor offsets even when a child's logical frame is
unchanged. Native adapters round absolute edges before subtracting parent origins.
Metadata view objects still exist, so fewer physical views does not imply fewer
allocated objects. Authored borders participate in border-box geometry; native
control chrome remains part of platform intrinsic measurement policy.

The recursive DOM/UIKit layout paths and Android flex traversal/cache are removed.
The standalone numeric flex APIs retained by native core packages are compatibility
utilities, not an alternative production renderer. The web prototype uses retained
presentation and the CSS conformance corpus instead of the old flex exports.

## Bounds and parser size

Public data retains depth 64 and existing byte limits. SDK-owned graph/layout JSON
uses a separate bounded depth of 512, allowing a valid nested layout tree to cross
an SDK bridge without relaxing public data decoding. Potential rendered depth is
bounded at 128 before evaluation, including component expansion and deepest-slot
fills; an evaluator check also covers retained subtrees. Logical keys use the
retained transport byte bound instead of the prototype's 4 KiB per-key ceiling.
Native description records enforce 128 levels, 10,000 described nodes and an
8 MiB transport budget before staging; committed subtree references retain the
tree's own logical-node accounting.

Runtime regex is removed. Finite style tokens and SVG numbers use small parsers;
the test-only regex dependency checks numeric and named token equivalence.
Registration preflight traverses compiled expressions, including inactive branches,
models and handler writes. Literal text containing `host.name` no longer invents
a host-binding requirement. Constant bracket access discovers the same binding as
dot access. Browser releases use Rust's size profile and Binaryen's normal
instruction optimization; native release profiles are unchanged. Browser-only
server validation, mocked verification and the obsolete per-node presentation-style
exports are removed. The shared behavior traces exercise the production browser
session API, including typed actions, model forwarding, finally blocks and outputs.

## Bundle comparison

Main baseline: `1801a06`, isolated checkout with its own installed workspace.
Both use the pinned compiler, binding generator and Binaryen toolchain. Byte
counts use the pinned Node size script (gzip level 9), rather than Vite's display
estimate. Existing ceilings pass without an increase.

| Bytes | Main | Retained renderer |
| --- | --- | --- |
| Wasm raw | 1,338,085 | 1,375,183 |
| Wasm gzip | 502,196 | 517,634 |
| Wasm Brotli | 375,983 | 391,705 |
| SDK ESM gzip | 61,677 | 65,661 |
| Playground JS gzip, including SDK | 68,840 | 70,392 |

The engine is 3.1% larger with gzip and 4.2% larger with
Brotli than the already optimized main baseline. Combined Wasm plus SDK ESM gzip
is 583,295 bytes versus 563,873. ESM sums compress each module separately;
the complete playground already includes the SDK and must not be added to it.
Optional React adds 1,720 ESM gzip bytes, excluding React itself; the editor entry
is 1,311 gzip bytes. The playground emits compressed Wasm sidecars and its preview
serves negotiated compression. Plain static servers without compression transfer
the raw asset. Production HTTP tests check CSP, CORS, MIME and transfer lengths.

Evidence: `artifacts/web/migration-production-sizes.log` and
`artifacts/web/migration-baseline-size-report.log`.

## Measurement conditions

Final browser and Android debug benchmark revision: `f6955d4`, clean tree.
Runtime implementation: `ef93311`; subsequent commits only correct the opt-in
Android release test host and report its actual build mode. The optimized Android
run used `236b719`; its raw method string incorrectly says debug, a reporting bug
fixed by `f6955d4`. The APK is a release, non-debuggable host with release Rust.
Its benchmark-only R8 rules retain shared instrumentation symbols while allowing
method optimization; this is an execution benchmark, not a native APK size test.
iOS uses the same runtime sources, Release Swift and release Rust.

Runs were sequential with builds/tests idle on an Apple M4 host. Native workloads
used an iOS 27 simulator and API 36 arm64 emulator with the Apple Metal host GPU.
Both were stopped before browser timing. Chrome 155.0.8059.85 and Firefox 157.0
ran headed. Main Chrome was rerun on that same Chrome version; the earlier .80
run remains historical evidence. Main Firefox used the same 157.0 version.

Each browser interaction runs 30 times; warm gates exclude the first action and
require at least 20 reported Event Timing durations. Missing/sparse entries remain
unmeasured. Browser paint timing is quantized and includes input delivery and the
next paint. Native timers start on the UI thread and end at graph/root layout;
they exclude physical input and compositor delivery. Scroll callback/RAF intervals
are scheduling proxies, not certified compositor FPS or touch-to-photon latency.
References provide context and do not waive the absolute gates. Single runs are
comparisons, not confidence intervals. The full method is in
[the interaction benchmark guide](interaction-performance.md).

Native baseline: the pre-migration release iOS and debug Android runs recorded in
that guide. No optimized Android main run exists, so release-versus-debug numbers
must not be presented as an architectural speedup.

## Browser interaction delay

| Browser | Screen | Action | Main warm p95 ms | Final warm p95 ms | Final warm n | Gate |
| --- | --- | --- | --- | --- | --- | --- |
| Chrome | Gallery | checkbox | 48 | 40 | 29 | Pass |
| Chrome | Gallery | switch | 48 | 40 | 29 | Pass |
| Chrome | Gallery | slider | 48 | 40 | 29 | Pass |
| Chrome | Gallery | editor | 48 | 48 | 29 | Pass |
| Chrome | Gallery | calendar | 72 | 80 | 29 | Miss |
| Chrome | Airbnb | editor | 56 | 56 | 29 | Miss |
| Chrome | Airbnb | favorite | 56 | 56 | 29 | Miss |
| Chrome | Steam | editor | 48 | 48 | 29 | Pass |
| Chrome | HTML reference | checkbox | 56 | 56 | 29 | Miss |
| Chrome | HTML reference | switch | 56 | 56 | 29 | Miss |
| Chrome | HTML reference | slider | 40 | 40 | 29 | Pass |
| Chrome | HTML reference | editor | 48 | 64 | 29 | Miss |
| Firefox | Gallery | checkbox | 32 | 32 | 28 | Pass |
| Firefox | Gallery | switch | 32 | 24 | 29 | Pass |
| Firefox | Gallery | slider | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | Gallery | editor | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | Gallery | calendar | 72 | 72 | 29 | Pass |
| Firefox | Airbnb | editor | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | Airbnb | favorite | 32 | 32 | 29 | Pass |
| Firefox | Steam | editor | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | HTML reference | checkbox | 16 | 16 | 26 | Pass |
| Firefox | HTML reference | switch | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | HTML reference | slider | Unmeasured | Unmeasured | 0 | Unmeasured |
| Firefox | HTML reference | editor | Unmeasured | Unmeasured | 0 | Unmeasured |

The simple-control/editor target remains **below 50 ms**, calendar **below
75 ms**. Chrome calendar (80 ms), Airbnb editor/favorite (56 ms), and several HTML
reference controls miss those absolute targets. Firefox keyboard/editor entries
do not establish a paint p95. All eight final workloads completed with empty
page/runtime error arrays; no misses were removed by rerunning for a better score.

The raw reports also retain disclosure, selection, popup, search, tab and close
actions, including the first sample and their CPU phases. For example, final
Chrome gallery p95 engine/render/layout CPU is 4.2/7.6/2.8 ms for checkbox and
17.3/24.2/11.5 ms for calendar. Switch, slider and fixed-size editor updates have
zero measured layout CPU after the paint-only guard. Renderer CPU includes layout
and must not be added to it.

## Browser scrolling

| Browser | Screen | Main RAF p95 ms | Final RAF p95 ms | Final gaps >25 ms / intervals | Wheel→scroll p95 ms | Handler p95 ms |
| --- | --- | --- | --- | --- | --- | --- |
| Chrome | Gallery | 18.6 | 18.6 | 4/1794 | 48.4 | 1.4 |
| Chrome | Airbnb | 18.6 | 18.6 | 0/1798 | 45.2 | 1.2 |
| Chrome | Steam | 18.6 | 18.7 | 4/1795 | 42 | 1 |
| Chrome | HTML reference | 18.6 | 18.7 | 8/1784 | 34.7 | 0.8 |
| Firefox | Gallery | 17.64 | 18.66 | 0/1802 | 35 | 1 |
| Firefox | Airbnb | 18.66 | 18.52 | 0/1801 | 35 | 1 |
| Firefox | Steam | 18.66 | 18.64 | 1/1797 | 35 | 1 |
| Firefox | HTML reference | 18.66 | 18.66 | 0/1801 | 36 | 1 |

Each screen scrolls for 30 seconds with trusted wheel input, reversing direction.
The gallery includes the observed controlled scroll area; Airbnb and Steam include
vertical and horizontal surfaces. Per-axis distributions and real scroll-event
counts are retained in JSON. Final RAF p95 is approximately 18.5–18.7 ms; Chrome
has 0/4/4/8 gaps on Airbnb/gallery/Steam/reference, Firefox 0/0/1/0. These results
do not prove that the compositor presented every callback.

## Native interactions

| Screen | Action | iOS main ms | iOS final ms | Android main debug ms | Android final debug ms | Android final release ms |
| --- | --- | --- | --- | --- | --- | --- |
| Gallery | Accept terms | 7.79 | 4.53 | 16.64 | 17.27 | 16.64 |
| Gallery | calendar | 48.88 | 36.04 | 73.35 | 88.71 | 57.74 |
| Gallery | disclosure | 31.17 | 7.19 | 39.6 | 34.13 | 18.09 |
| Gallery | Notifications | 13.81 | 3.79 | 24.34 | 19.99 | 14.46 |
| Gallery | slider | 13.75 | 3.42 | 23.46 | 16.75 | 11.01 |
| Airbnb | editor | 18.92 | 15.82 | 13.94 | 14.22 | 11.7 |
| Airbnb | search.close | 20.74 | 8.23 | 26.86 | 26.38 | 18.94 |
| Airbnb | search.open | 20.53 | 10.05 | 19.53 | 19.24 | 18.24 |
| Steam | editor | 17.69 | 4.38 | 11.76 | 12.7 | 9.47 |
| Steam | search.close | 19.26 | 5 | 23.39 | 24.24 | 17.6 |
| Steam | search.open | 18.6 | 5.55 | 19.31 | 21.37 | 11.96 |

Each cell is p95 of 20 logical interactions on real platform controls. All final
native reports contain no runtime errors. iOS calendar improves from 48.88 to
36.04 ms. Android debug calendar regresses from 73.35 to 88.71 ms (20.9%); release
measures 57.74 ms. The debug regression remains a known performance limitation;
Performance acceptance is not claimed for this case. The release column is useful production-build context,
not a comparison against an equivalent optimized main build.

## Native scrolling and rendering attribution

| Host | Screen | Main interval p95 ms | Final interval p95 ms | Final gaps >25 ms / intervals | Request→callback p95 ms | Scroll callback CPU p95 ms | Offset changes |
| --- | --- | --- | --- | --- | --- | --- | --- |
| iOS | Gallery | 16.67 | 16.67 | 0/1799 | 16.73 | 7.15 | 3580 |
| iOS | Airbnb | 16.67 | 16.67 | 1/1797 | 16.74 | 1.47 | 8940 |
| iOS | Steam | 16.67 | 16.67 | 0/1799 | 16.7 | 1.32 | 7165 |
| iOS | Native reference | 16.67 | 16.67 | 0/1799 | — | 0.27 | 1799 |
| Android debug | Gallery | 83.33 | 33.33 | 149/1641 | 34.77 | 0.23 | 3156 |
| Android debug | Airbnb | 33.33 | 33.33 | 145/1649 | 33.16 | 0.47 | 6199 |
| Android debug | Steam | 33.33 | 33.33 | 141/1653 | 34.9 | 0.47 | 6371 |
| Android debug | Native reference | 33.33 | 33.33 | 176/1602 | 36.43 | 0.36 | 1596 |
| Android release | Gallery | No release baseline | 33.33 | 154/1643 | 34.57 | 0.33 | 3155 |
| Android release | Airbnb | No release baseline | 33.33 | 138/1646 | 34.01 | 0.36 | 6189 |
| Android release | Steam | No release baseline | 33.33 | 158/1629 | 35.11 | 0.38 | 6273 |
| Android release | Native reference | No release baseline | 33.33 | 146/1632 | 34.83 | 0.21 | 1630 |

Native workloads use 30 seconds per screen and verify actual overflowing extents
and changing offsets. Android's callback CPU excludes work posted to the queue;
reports separately retain main-thread CPU between callbacks. Final debug gallery
CPU between callbacks is 7.78 ms p95, release 7.04 ms. Android main gallery callback
pacing was 83.33 ms p95 with 433/894 intervals over 25 ms; final debug is 33.33 ms
with 149/1,641. The final native reference is also 33.33 ms, so an emulator frame
interval cannot establish a physical-device scrolling target.

The separate final gallery Perfetto trace includes UI, RenderThread, GPU and
FrameTimeline data. UI `Choreographer#doFrame` is 5.223 ms p95, RenderThread
`DrawFrames` 32.549 ms, `eglSwapBuffersWithDamageKHR` 31.623 ms and buffer dequeue
31.102 ms. Those nested operations must not be added together. Across startup,
interactions and scrolling, FrameTimeline tags 73 frames with App Deadline Missed
and 10 as Dropped Frame, with frequent Prediction Error/Buffer Stuffing labels.
This is diagnostic attribution, not an acceptance timing run or device FPS claim.

For 20 traced calendar root layouts, phase p95 is describe 3.950 ms, prepare
3.738 ms, natural targets 2.184 ms, presented compute 2.008 ms, commit 1.324 ms,
native measurement 0.597 ms and native tree application 0.177 ms. Final release
iOS calendar retained layout is 9.38 ms p95 (describe 1.82, prepare 2.24, solve 4.31,
apply 0.68); renderer patch is 14.58 ms and includes nested work.

Evidence: `artifacts/android/migration-production-trace/frame.perfetto-trace`,
`frame-summary.csv`, and versioned `fixtures/performance/android-gallery.{pbtxt,sql}`.

## Startup and working set

| Browser | Screen | Main prepare ms | Final prepare ms | Main mount→layout ms | Final mount→layout ms | Wasm linear bytes before→after workload | Physical/logical mounts | Retained layout nodes |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Chrome | Gallery | 43.1 | 29.3 | 53.7 | 65.4 | 7,208,960 → 10,092,544 | 279/279 | 254 |
| Chrome | Airbnb | 32.8 | 23.5 | 40.2 | 44 | 7,602,176 → 8,323,072 | 250/251 | 202 |
| Chrome | Steam | 29.3 | 21 | 36.1 | 41 | 6,815,744 → 7,077,888 | 216/218 | 172 |
| Firefox | Gallery | — | 25 | — | 107 | 7,208,960 → 9,961,472 | 279/279 | 254 |
| Firefox | Airbnb | — | 23 | — | 61 | 7,602,176 → 8,323,072 | 250/251 | 202 |
| Firefox | Steam | — | 23 | — | 54 | 6,815,744 → 7,077,888 | 216/218 | 172 |

These startup values are one first benchmark attachment per screen, after SDK/
Wasm initialization. They exclude fetch/download/Wasm initialization and are not
cold-start percentiles. Main Chrome gallery Wasm linear memory was
4,587,520 → 5,111,808 bytes, with 843 JS geometry-cache entries estimated at
2,130,812 bytes. The new renderer removes that JS geometry cache but grows Wasm
linear memory; these figures are not whole-process retained heap. Final Chrome
gallery text metrics retain 256 entries, estimated 181,106 bytes. Explicit cache
bounds and repeated-edit resource tests remain the correctness checks, rather
than treating this short observation as leak proof.

| Screen | iOS session ready→layout ms | iOS response complete→layout ms | iOS footprint bytes before→after scroll | Android release process PSS KiB before→after scroll |
| --- | --- | --- | --- | --- |
| Gallery | 55.1 | 73.28 | 32,983,416 → 36,374,904 | 67,932 → 67,907 |
| Airbnb | 44.98 | 61.96 | 34,163,064 → 39,750,008 | 108,019 → 109,445 |
| Steam | 72.27 | 89.48 | 35,768,696 → 35,441,016 | 93,350 → 98,686 |

Native startup is also a single observation per screen. Footprint/PSS include
platform resources and caches and cannot be compared directly with Wasm linear
memory. Native reports retain process memory and actual scroll extents/movement.

## Validation and merge status

Implementation is complete across DOM, UIKit and Android. Final local validation:

- Rust workspace formatting, strict Clippy and tests passed, including full/fresh
  layout, replay, incremental evaluation, intrinsic replacement/removal and bounds
  oracles. CLI component installation/registry checks passed (15 cases).
- Python and Swift UniFFI corpora passed (43 cases each), including typed
  measurement, cancellation/effects and JSON/layout contracts. A fresh published
  Android facade consumer loads the transitive native library. The isolated
  negative ABI check rejects an intentionally incompatible library; Android core
  unit tests pass.
- Swift package tests passed (46); UIKit contract/motion/layout tests passed (50),
  plus the native text probe. Android renderer/probe checks passed (35 distinct
  cases). The timing-sensitive rapid-retarget test failed in the simultaneous
  validation workload, then passed alone without a code change.
- Browser conformance passed 267 distinct cases across Chromium, Firefox and
  WebKit; 3 cases were skipped. Firefox's accessibility/modal input test timed out
  during simultaneous validation and passed its isolated rerun unchanged.
- Backend tests passed (52). Web type/format checks, size ceilings, production
  playground checks and packed bare ESM, optional React/Vite and Astro SSR/client
  consumers passed. Optimized Android layout smoke and all native timing tests
  completed successfully. Apple targets and four Android ABIs compile.

Logs and raw measurements remain under ignored `artifacts/{rust,web,ios,android}`
with the `migration-production-*` prefix. Browser baseline directories are
`migration-main-current-browser` (Chrome) and `migration-main-benchmark` (Firefox).
Native baseline artifacts remain linked by the interaction benchmark guide.
`artifacts/rust/migration-production-provenance.json` records source and binary
identities; raw browser JSON records revision, dirty state and Wasm hash.

The stack is prepared for review in order **#30 → #31 → #32 → #33 → #34 → #35 →
#36 → #37**, and remains unmerged. Known performance misses above are retained.
Physical-device touch/presentation acceptance remains unmeasured. Hosted GitHub
checks require a successful run after the repository's billing restriction is
resolved; local validation does not make those hosted checks green.
