# Shared-engine interaction and scrolling benchmark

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

The Kotlin motion pool tracks its first free position and scans fragmented
ranges without iterator allocation. Full pools fail immediately; capacity,
contiguous color groups and first-fit reuse remain unchanged. The class-token
separator regex is also compiled once.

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
