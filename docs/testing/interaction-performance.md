# Shared-engine interaction and scrolling benchmark

Current retained-renderer results, main comparisons, bundle sizes and remaining
misses are in the [release validation report](shared-renderer-release.md). The
dated results below preserve the earlier checkpoints.

This suite exercises the component gallery, Airbnb Explore and Steam Home using
the shared backend documents and component XML. It complements the historical
[performance assessment](performance.md), which predates the Rust runtime migration.

## Running it

Build first, then run timing workloads sequentially with other builds and tests
idle. Keep the browser visible and in the foreground. Headless results are useful
for diagnostics but do not establish the visible-response target.

```sh
scripts/web build
scripts/web export
RELO_BENCH_SERVER=1 scripts/web dev --port 4176 --strictPort
# In a separate terminal, with that server left running:
RELO_BENCH_REPEATS=30 RELO_BENCH_SCROLL_SECONDS=30 scripts/web benchmark

scripts/ios performance-build ONLY_ACTIVE_ARCH=YES
scripts/ios performance-run -resultBundlePath artifacts/ios/interaction-scroll.xcresult
scripts/ios test-attachments artifacts/ios/interaction-scroll.xcresult \
  artifacts/ios/interaction-scroll-attachments
scripts/android performance-test
```

For native frame-pacing measurements, start the Android emulator with
`RELO_ANDROID_GPU=host scripts/android start relo-api36 --window` after stopping
an existing instance. The default remains software rendering for existing
development/CI workflows. Reports record the actual graphics driver. Add
`-Pandroid.testInstrumentationRunnerArguments.reloScreen=components-controls`
(or `airbnb-explore`, `steam-home`, `native-reference`) to select a diagnostic run.

The browser command uses installed Chrome and Playwright Firefox, one at a time,
including a plain browser-control reference with 300 static text siblings.
`scripts/web browsers firefox` installs the latter. `RELO_BENCH_BROWSER=chrome` or
`firefox` and `RELO_BENCH_SCREEN=components-controls`, `airbnb-explore` or `steam-home`
limit diagnostic runs. `RELO_BENCH_OUTPUT` selects the output directory;
`RELO_BENCH_ASSERT=1` fails a missed warm interaction gate. The default output is
`artifacts/web/benchmark/`. Disabling benchmark-server HMR prevents source edits
from interrupting a run; normal development retains HMR.

To measure the optimized Android host, opt in to release instrumentation. This
adds the test activity and local debug signing only for this benchmark build;
normal release configuration is unchanged. Instrumentation shares the host's
dependencies, so benchmark-only R8 rules retain symbols while allowing method
optimization. Use this to measure execution, not production APK size.

```sh
scripts/android gradle :examples-app:assembleRelease \
  :examples-app:assembleReleaseAndroidTest -PreloPerformanceRelease=true
scripts/android adb install -r \
  android/examples-app/build/outputs/apk/release/examples-app-release.apk
scripts/android adb install -r \
  android/examples-app/build/outputs/apk/androidTest/release/examples-app-release-androidTest.apk
scripts/android adb reverse tcp:8094 tcp:8094
# Start an isolated backend with scripts/backend serve --port 8094 first.
scripts/android adb shell am instrument -w \
  -e class com.relo_ui.examples.ScreenPerformanceTest -e reloPerformance 1 \
  -e reloBackendURL http://127.0.0.1:8094 \
  com.relo_ui.examples.test/androidx.test.runner.AndroidJUnitRunner
scripts/android adb pull /sdcard/Download/relo-performance/screen-performance.json \
  artifacts/android/performance/release-screen-performance.json
```

Restore debug host/test APKs before running `connectedDebugAndroidTest`. Reports
record `host_build`; compare release and debug results in separate columns.

## Workloads and interpretation

- Browser: trusted checkbox/switch clicks, slider keys, disclosure, select,
  calendar, dialog, editor, search, favorites and tab changes. Each action has a
  raw sample. The first sample per label is excluded only from the warm gate;
  the complete distribution remains in the report. Targets are p95 below 50 ms
  for simple controls and editors, below 75 ms for the calendar. Local deterministic
  actions exclude backend latency. Steam starts with populated account lists so
  switching tabs exercises content rather than an empty state.
- Browser scroll: 30 seconds per screen split across its available axes, observed
  scroll handlers (including the gallery's controlled scroll area), and virtual
  lists when present, reversing
  direction with real wheel events. The driver chooses an exposed point belonging
  to the target scroller, avoiding nested carousels that contain wheel input.
  Insufficient actual scroll events fail the workload. Reports include each axis,
  frame intervals, gaps over 25 ms, wheel-to-scroll observation and handler delay.
- Browser reference: the same click/key APIs, Event Timing observer, settling
  interval and wheel driver on plain HTML checkbox/switch/range/editor controls.
  It establishes context for the browser/input driver's baseline latency; it does
  not replace the absolute gates or establish a visually matched native app.
- Native: 20 alternating/repeated logical interactions per control through real
  UIKit/Android View attachments, including checkbox, switch, slider, disclosure,
  calendar and search/editor flows. A sample must reach a changed graph and layout
  within two seconds. Android reveals targets before timing and explicitly
  measures/layouts the activity root after graph completion. UIKit calls
  `layoutIfNeeded` on the remote controller. Timers start on the UI thread,
  excluding test-thread handoff and OS input delivery. These logical/root-layout
  markers do not certify popup-window or compositor presentation.
- Native scroll: 30 seconds per screen, driving native scroll offsets in both
  directions through display callbacks and actual observed-metrics handlers.
  Both report request-to-next-display-callback.
  These are main-thread scheduling proxies, not physical scroll-to-photon delay.
  Android's synchronous scroll callback work excludes handlers posted to the
  message queue; main-thread CPU between callbacks includes that posted work,
  layout and drawing. The plain native references provide scheduling context,
  without claiming visual equivalence to the complete examples.

Browser Event Timing measures input-to-next-paint, rounded by the browser and
subject to its reporting threshold. Missing entries stay null, never zero.
Interaction gates remain unmeasured when fewer than 20 warm durations are reported;
sparse Firefox key/editor entries cannot establish a reliable p95. The default
is 30 repetitions, and raw sample/report counts are retained. Engine
and renderer timings diagnose CPU work; renderer time includes nested layout and
must not be added to it. RAF/display callback intervals expose scheduling gaps but
cannot certify compositor FPS. Simulator/emulator numbers do not replace device
acceptance. In particular, cold keyboard startup is outside the settled-scroll
window and is not represented by warm editor latency.

Browser reports retain the revision, dirty-file list, Wasm hash, browser version,
machine information, raw event entries, phase samples, screenshots and runtime
errors. Native test artifacts preserve raw interaction samples and summarized
scroll distributions. Keep generated evidence under ignored `artifacts/`.

## Implementation and bounds

The Rust engine suppresses preparation on equal writes, borrows scope roots during
expression lookup and borrows template-fill ASTs. Loop item bindings share base
props/data and enclosing item values instead of copying the full props dictionary
for each calendar day or list row. It caches validated primitive
inputs and isolated component expansions. Expansion reuse requires equal props,
scoped environment and complete private state, and is disabled for caller-authored
fills. A component that reads `host` requires the entire host snapshot to match;
nested cache hits propagate that dependency. Host-independent components remain
reusable when an unrelated binding changes. Immutable rendered child arrays share
storage, and late label/popup refs copy only affected paths. Hits restore targets,
refs, boundaries and native inputs, and charge the original expression/instance/icon work. Failed candidates never
become the source of a later retained graph.

Large constant array/record bindings are prepared once with their original work
and depth metadata. Runtime evaluation still charges that work. Failed constant
preparation retains the original expression and its lazy error behavior.

Compact graph transport is opt-in at the FFI boundary and enabled by the maintained
web, Swift and Kotlin facades. Themes travel once per snapshot; unchanged subtrees
reference the committed graph. The public render-node shape and default direct
FFI snapshot remain compatible. Resets/replacements send self-contained graphs.
All facades retain effects and root events accompanying candidates until graph
checkpoints settle, and discard canceled offers. Closing a search sheet and then
navigating cannot lose the navigation effect while accepting the sheet update.

The DOM renderer retains unchanged branches and geometry, reads typography before
recursive geometry writes, and measures text with the browser. Adapter intrinsic
size changes invalidate that node and its ancestors. Focus/pressed state, scoped
direction/theme, typography, selection, list windows and motion retain their own
invalidation paths. Paint-only animations do not force layout. Text-motion
inheritance is resolved once per branch, and working-set caches avoid repeatedly
compiling styles while walking a substantial screen. Text/editor values and labels
update independently of paint inputs, so they do not reset unchanged fonts and borders.
Horizontal carousels contain overscroll on their own axis while vertical wheels
continue scrolling the enclosing page.

Geometry revisions increase monotonically. Measurements of an obsolete revision
are removed when a node changes or is destroyed, while proposals for its current
revision remain reusable. Keeping historical revisions filled the bounded cache
with entries that could never be hit again and evicted unchanged gallery branches.

Animation target reads are batched before writes. Animation callbacks paint entries
that were active before sampling, including the final sample that settles an animation. Previously
static geometry still updates its presentation baseline before motion is enabled.

The Kotlin layout bridge reuses Rust's immutable numeric main-size proposals and
finished geometry. It still invokes every intrinsic measurement callback with the
current children; measured cross sizes are part of the geometry key. Cached values
contain no views, callbacks or foreign handles. Returned geometry lists remain
caller-owned, and cache access is synchronized for independent host threads.

Android flex containers also reuse proposals within one native measurement
traversal. Nested intrinsic/final proposals otherwise repeat descendant work
before Android clears its layout-request flags. Reusing a proposal restores its
final child constraints, including text wrapping, and skips already-applied
geometry. Layout requests, detachment and the next traversal invalidate this
small cache. It does not retain historical node revisions or animation frames.
Unchanged sibling layout parameters are preserved, and actual style changes
request layout explicitly. Resolved scoped themes are shared within a render
pass, including separate light/dark contexts; the temporary lookup is cleared
after rendering. Scroll/list drawing clips explicitly to its viewport even when
ancestor layouts permit overflow.

The browser and Kotlin motion pools track their first free position and fail
immediately at capacity. Kotlin also scans fragmented contiguous ranges without
iterator allocation. Capacity, row initialization, contiguous color groups and
first-fit reuse remain unchanged. Android's class-token separator regex is
compiled once.

| Cache | Entry bound | Estimated byte bound |
| --- | ---: | ---: |
| Rust validated primitives, per stage | 2,048 | 4 MiB |
| Rust isolated expansions, per stage | 512 | 8 MiB |
| Facade decoded themes, per session | 16 | 1 MiB |
| Browser geometry proposals | 2,048 | 16 MB |
| Browser intrinsic text sizes | 512 | 512 KiB |
| Browser parsed layout styles | 512 | 1 MiB |
| Browser motion plans | 512 | 1 MiB |
| Kotlin numeric main-size proposals | 512 | 1 MiB |
| Kotlin numeric finished geometry | 512 | 2 MiB |
| Kotlin parsed layout styles | 512 | 1 MiB |
| Android flex measurement proposals | 8 per container, current traversal | Bounded by current view tree |

Byte bounds estimate retained cost rather than allocator/process RSS. Text size
entries contain numbers and keys, not DOM elements. Geometry snapshots share child
snapshots; their accounting conservatively charges shared descendants. Closing or
disposing releases per-session/per-surface caches. Existing contract resource
limits and synchronous effect/command ordering still apply.

Shared style and numeric layout caches retain only bounded process-wide data.

## Browser measurements (2026-10-18)

Source `44013c5b62382f927ff64fde9bf85a08ecf11612` (clean working tree), Wasm SHA-256
`c96cd87113853a515037392d897c31b9b9ab852bee9a357f11483bd87667754d`.
Apple M4, Darwin 26.0.0 arm64;
visible Chrome 155.0.8059.80 and Firefox 157.0, run
sequentially with native emulators stopped. All eight reports record a
visible, focused document. Each workload ran 30 repetitions and 30 seconds
of scrolling. Raw evidence and screenshots are in
`artifacts/web/benchmark-motion-final/`.

The table excludes the first repetition per label. Cells are warm p95 ms
followed by the number of reported durations in brackets (out of 29).
A dash means fewer than 20 durations: the available observations do not
establish acceptance. Bold values miss an explicit absolute interaction
gate; complex open/close, disclosure, select and tab operations remain
visible without silently treating them as simple-control gate passes.

| Screen / interaction | Chrome p95 ms [n] | Firefox p95 ms [n] |
| --- | ---: | ---: |
| components-controls / checkbox | 48 [29] | 40 [28] |
| components-controls / switch | 40 [29] | 32 [29] |
| components-controls / slider | 48 [29] | — [1] |
| components-controls / disclosure | 56 [29] | 48 [29] |
| components-controls / select.open | 72 [29] | 48 [29] |
| components-controls / select.choose | 72 [29] | 56 [29] |
| components-controls / calendar | 72 [29] | 72 [29] |
| components-controls / dialog.open | 72 [29] | 48 [29] |
| components-controls / editor | **56 [29]** | — [2] |
| components-controls / dialog.close | 56 [29] | 48 [29] |
| airbnb-explore / search.open | 72 [29] | 72 [29] |
| airbnb-explore / editor | **56 [29]** | — [1] |
| airbnb-explore / search.close | 56 [29] | 24 [27] |
| airbnb-explore / favorite | **56 [29]** | 40 [29] |
| airbnb-explore / tab | 72 [29] | 56 [29] |
| steam-home / search.open | 56 [29] | 48 [29] |
| steam-home / editor | 48 [29] | — [1] |
| steam-home / search.close | 72 [29] | 40 [29] |
| steam-home / tab | 72 [29] | 72 [29] |
| browser-controls / checkbox | **56 [29]** | 16 [20] |
| browser-controls / switch | **56 [29]** | — [0] |
| browser-controls / slider | 40 [29] | — [0] |
| browser-controls / editor | 48 [29] | — [0] |

### Scrolling

Each screen’s 30-second workload is split across its available surfaces.
Intervals are RAF pacing; wheel-to-scroll is main-thread observation,
not compositor presentation. Counts verify actual scroll activity.

| Browser / screen / axis | Duration s | Interval p95 ms | Gaps >25 ms / intervals | Wheel-to-scroll p95 ms | Scroll observations |
| --- | ---: | ---: | ---: | ---: | ---: |
| chrome / components-controls / vertical | 15.0 | 18.70 | 5 / 894 | 33.70 | 840 |
| chrome / components-controls / vertical-observed | 15.0 | 18.60 | 0 / 899 | 49.80 | 450 |
| chrome / airbnb-explore / vertical | 15.0 | 18.60 | 0 / 899 | 46.90 | 750 |
| chrome / airbnb-explore / horizontal | 15.0 | 18.70 | 1 / 899 | 34.30 | 831 |
| chrome / steam-home / vertical | 15.0 | 18.70 | 0 / 900 | 42.00 | 806 |
| chrome / steam-home / horizontal | 15.0 | 18.70 | 2 / 898 | 44.90 | 770 |
| chrome / browser-controls / vertical | 30.0 | 18.60 | 0 / 1800 | 43.50 | 1490 |
| firefox / components-controls / vertical | 15.0 | 18.66 | 0 / 899 | 36.00 | 442 |
| firefox / components-controls / vertical-observed | 15.1 | 18.66 | 0 / 899 | 34.00 | 448 |
| firefox / airbnb-explore / vertical | 15.1 | 18.66 | 0 / 901 | 36.00 | 442 |
| firefox / airbnb-explore / horizontal | 15.1 | 18.66 | 0 / 901 | 35.00 | 440 |
| firefox / steam-home / vertical | 15.0 | 18.66 | 0 / 899 | 35.00 | 448 |
| firefox / steam-home / horizontal | 15.1 | 18.66 | 0 / 901 | 36.00 | 450 |
| firefox / browser-controls / vertical | 30.1 | 18.66 | 1 / 1800 | 36.00 | 893 |

### CPU and retained measurements

These CPU distributions include all 30 repetitions, including the first.
Renderer includes layout; do not add those two columns.

| Browser / screen / interaction | Engine p95 ms | Renderer p95 ms | Nested layout p95 ms |
| --- | ---: | ---: | ---: |
| chrome / components-controls / checkbox | 6.80 | 7.30 | 3.40 |
| chrome / components-controls / editor | 6.50 | 5.00 | 1.20 |
| chrome / components-controls / calendar | 16.70 | 21.90 | 10.80 |
| chrome / airbnb-explore / editor | 6.20 | 3.10 | 0.60 |
| chrome / airbnb-explore / favorite | 9.80 | 8.80 | 2.90 |
| chrome / steam-home / editor | 5.40 | 3.50 | 0.60 |
| firefox / components-controls / checkbox | 9.00 | 23.00 | 12.00 |
| firefox / components-controls / editor | 9.00 | 6.00 | 2.00 |
| firefox / components-controls / calendar | 20.00 | 49.00 | 24.00 |
| firefox / airbnb-explore / editor | 8.00 | 4.00 | 2.00 |
| firefox / airbnb-explore / favorite | 12.00 | 29.00 | 12.00 |
| firefox / steam-home / editor | 8.00 | 5.00 | 1.00 |

Gallery geometry working sets after the complete repeated-edit workload:

| Browser | Geometry entries | Estimated retained bytes | Intrinsic text entries |
| --- | ---: | ---: | ---: |
| chrome | 843 | 2,130,812 | 141 |
| firefox | 874 | 2,100,638 | 149 |

### Acceptance and remaining work

Calendar meets the original <75 ms warm p95 gate in both browsers at 72 ms.
Chrome gallery checkbox/switch/slider meet <50 ms, as does Steam editor.
Firefox checkbox/switch and Airbnb favorite meet their gates. Firefox keyboard
slider/editor observations are too sparse to establish their p95s.

Chrome gallery editor and Airbnb editor/favorite remain at 56 ms, missing the
<50 ms absolute goal. The plain HTML reference also reaches 56 ms for checkbox
and switch, but its editor reaches 48 ms: the reference provides context and
**does not excuse the remaining editor cost**. Engine/render CPU phases and raw
samples are retained to support further profiling. No thresholds were relaxed;
the asserted complete workload exits nonzero for these remaining misses.

The next browser step is a focused trace of preparation/transport and editor
rendering under a stable presentation baseline. Deferring state commits or
moving the engine to a worker would change ordering and delivery behavior; those
require a separate design and evidence before adoption. Android's remaining
scroll-pacing limitation is recorded below. Physical-device input/presentation
acceptance remains outstanding on both native platforms.

## Native measurements (2026-10-18)

Apple M4 host. UIKit used a release build with release Rust on the iOS 27.0
simulator (reported device `iPhone19,2`). Android used an API 36 arm64 emulator,
debug test host with release Rust, and the host Apple M4/Metal graphics driver.
Native runs were sequential. Every interaction below has 20 raw samples; values
are nearest-rank p95 milliseconds from logical dispatch through changed graph
and root layout. These are **not browser input-to-paint measurements**.

| Screen / interaction | UIKit p95 ms | Android Views p95 ms |
| --- | ---: | ---: |
| components-controls / Accept terms | 7.79 | 16.64 |
| components-controls / Notifications | 13.81 | 24.34 |
| components-controls / slider | 13.75 | 23.46 |
| components-controls / disclosure | 31.17 | 39.60 |
| components-controls / calendar | 48.88 | 73.35 |
| airbnb-explore / search.open | 20.53 | 19.53 |
| airbnb-explore / editor | 18.92 | 13.94 |
| airbnb-explore / search.close | 20.74 | 26.86 |
| steam-home / search.open | 18.60 | 19.31 |
| steam-home / editor | 17.69 | 11.76 |
| steam-home / search.close | 19.26 | 23.39 |

The simple-control/editor <50 ms and calendar <75 ms goals are met for these
native logical/layout proxies. Android calendar diagnostic p95 was 4,999 ms
before the numeric bridge and traversal caches, allocator and scoped-theme fixes;
it is now 73.35 ms. That comparison uses the same logical/layout clock, but is
not a controlled compositor or GPU comparison.

| 30-second scroll workload | UIKit interval p95 ms | UIKit gaps >25 ms / intervals | Android interval p95 ms | Android gaps >25 ms / intervals | Android main-thread CPU p95 ms |
| --- | ---: | ---: | ---: | ---: | ---: |
| components-controls | 16.67 | 0 / 1799 | 83.33 | 433 / 894 | 1.32 |
| airbnb-explore | 16.67 | 0 / 1799 | 33.33 | 130 / 1658 | 5.76 |
| steam-home | 16.67 | 0 / 1798 | 33.33 | 131 / 1673 | 5.69 |
| native-reference | 16.67 | 0 / 1798 | 33.33 | 150 / 1648 | 1.21 |

| Scroll request to next callback | UIKit p95 ms | Android p95 ms |
| --- | ---: | ---: |
| components-controls | 16.69 | 89.41 |
| airbnb-explore | 16.69 | 31.91 |
| steam-home | 16.69 | 32.16 |

UIKit has no >25 ms callback gaps in these four simulator workloads. Android
Airbnb and Steam have the same 33.33 ms p95 interval as the plain native reference.
**Android gallery scrolling remains below the desired pacing**: 83.33 ms p95,
despite 1.32 ms p95 main-thread CPU between callbacks. Low CPU does not prove
the renderer is innocent: render-thread, GPU, emulator scheduling and physical
input/presentation are unmeasured. This result requires an Android device trace
before claiming smooth native scrolling or choosing further rendering changes.
The native stress workload moves available native scrollers simultaneously;
the browser measures each surface/axis separately, so their pacing tables are
not directly comparable.

Raw native evidence (ignored build artifacts):

- Android: `artifacts/android/performance/screen-performance.json`.
- UIKit: `artifacts/ios/final-shared-interaction-scroll.xcresult`; exported JSON in
  `artifacts/ios/final-shared-interaction-attachments/` (`11913FAA…` interactions,
  `242782D3…` scrolling).
- Android diagnostic baseline: `artifacts/android/diagnostic-layout-before.json`.

## Validation and payload

Local validation passed Rust formatting, strict Clippy and workspace tests;
Swift/Kotlin core and binding checks; 222 browser regressions across Chromium,
Firefox and WebKit; production playground and packed ESM/Vite/React/Astro
consumers; UIKit integration and the three example UI flows; Android lint and
connected renderer/example checks. Targeted native regressions cover live
intrinsic measurements, traversal bounds, sibling constraints, viewport pixels,
fragmented motion allocation and scoped themes. Hosted GitHub jobs could not
start because of account billing/spending limits; these are local results.
One Firefox focused-editor list-windowing case failed in an earlier run, then
passed five targeted repetitions and the subsequent full 222-test run.

The final Wasm is 1,338,085 bytes raw, 502,196 gzip and 375,983 Brotli. SDK ESM
modules total 256,225 raw / 61,677 gzip / 53,332 Brotli bytes when compressed
individually. Compressed sizes require the server to serve compressed assets;
they are not the transfer size of an unconfigured Python static server. The
playground build emits precompressed assets and the preview server negotiates
encoding. See `artifacts/web/motion-pool-sizes.log` for the full breakdown.
