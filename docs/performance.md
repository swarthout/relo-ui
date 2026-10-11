# ReloUI performance

The October 2026 performance implementation targets 60 Hz, starting with the iOS examples. UIKit remains the sole iOS renderer; SwiftUI hosts it. Protocol version, shared XML components, backend templates and deployment baselines are unchanged. Physical iPhone 16e acceptance and 120 Hz work are deferred.

## Changes

- Equal data, state and host-binding values no longer publish unchanged presentations. Synchronous script writes batch until an effect/await checkpoint or handler completion. Controlled change forwarding remains synchronous; failed validation preserves the previous presentation and already-written logical state.
- Expressions reuse results when their dependencies are equal. Validated props and expanded classes are cached. iOS component expansions track state/model/host reads and lexical fills, retaining logical targets and unread state independently of native presentation. Cached evaluation still charges the original resource work. Presentation revisions let both native renderers retain unchanged branches.
- UIKit caches measurements by proposal and invalidates affected ancestors when geometry changes. Fixed geometry avoids descending merely to rediscover a known size. Styles, merged themes and fonts are reused; unchanged fonts and layer values are not reassigned. Paint-only scrollbar/range updates do not invalidate ancestor measurements. RTL, scoped fonts, traits, selection and visibility participate in invalidation.
- Downloaded JSON/XML is prepared in the repository actor. Initial document and independent host-state requests run concurrently. Equal refreshes reuse prepared documents; changed source replaces the session document. First appearance avoids a redundant refresh.
- Images start after bounds are known, within every enclosing viewport plus a 100-point prefetch margin. Requests use 64-pixel longest-edge buckets, share in-flight work, and have independent cancellable subscribers. Canceling the last subscriber removes queued work. A usable image survives a size-only request change. Lists use keyed UIKit diff/reconfiguration rather than full reloads, preserving logical edits across recycling. Shadows have layout-derived paths.
- Popup focus discovery stops at the first matching view. Automatic initial focus runs after two display-link callbacks so keyboard startup is outside the initial panel patch. Closing/detaching cancels it; explicit focus/blur commands take priority. Logical state and explicit commands are not delayed.
- Android receives equal-write suppression, expression/prop/class reuse and presentation revision skips. Its existing keyed list diff and image implementation remain the baseline. Whole-component expansion caching and UIKit-specific measurement/image changes are not automatically copied into Android.

The syntax cache has 16 entries and an approximately 4 MiB cost limit. Per-session component snapshots have an estimated 8 MiB/8,192-target limit. UIKit caches at most 32 measurement proposals per node, 512 parsed styles and 32 merged themes; font cache count limit is 256. Decoded image cache cost limit is 16 MiB, with four active downloads/decodes and a 2,048-pixel longest-edge cap. `NSCache` limits are eviction policies, not a process-memory guarantee. The contract's existing live-value, source, instance, icon and evaluation limits still apply.

## Measured results

Optimized Swift core probes used the same downloaded example documents as the assessment baseline (`fd819aa`). They ran on this Mac, without UIKit; native OTP/timer decoders were stubbed. These CPU diagnostics are not device timings.

| Work | Before | After |
| --- | ---: | ---: |
| Components scroll metrics → graph callback, median | 10.78 ms | 1.66 ms |
| Equal data update, complex examples | 6.34–12.22 ms | Below probe's useful timer resolution |
| Publications for 20 equal updates per screen | 20 | 0 |
| Components session creation, median | 12.57 ms | 16.28 ms |
| Airbnb Explore session creation, median | 12.93 ms | 19.95 ms |
| Steam Home session creation, median | 11.48 ms | 15.84 ms |

Initial session construction costs more because it captures dependencies and reusable component snapshots. Subsequent work benefits from that metadata. The post-change first Airbnb search-open core sample was 4.44 ms; the earlier repeated-open baseline was 10.54 ms. Those workloads differ because repeated identical opens now correctly produce no publication, so this is not a matched percentile comparison.

Release simulator loading tests create a fresh session and native attachment on each request, including nine prepared-document/ETag repeats per screen:

| Screen | First response delivery → initial layout | Warm p95 (9 samples) |
| --- | ---: | ---: |
| Components controls | 146.41 ms | 43.08 ms |
| Airbnb Explore | 87.76 ms | 41.97 ms |
| Steam Home | 37.19 ms | 34.52 ms |

The first values are individual samples, not cold percentiles. These durations include document preparation, session construction and settled initial layout after response delivery. They exclude image completion and do not establish time to a presented frame.

Components dialog open → layout measured 16.13 ms on the first open and 4.08–6.70 ms on nine repeats. Open → focused field was 218.30 ms initially and 30.03–52.62 ms thereafter, including the intentional focus scheduling delay. Cold first-responder work still took 182.27 ms; a separate plain native text-field reference took 109.08 ms on first focus. Initial panel response improved, but cold keyboard work remains a simulator limitation requiring further device comparison.

Final optimized simulator runs produced these app run-loop pacing results:

| Screen | 30-second ticks | Intervals >25 ms | Interval p95 | Local open → layout | Model edit → layout p95 (20 samples) |
| --- | ---: | ---: | ---: | ---: | ---: |
| Components controls | 1,799 | 0 | 16.67 ms | 15.53 ms | 15.04 ms |
| Airbnb Explore | 1,799 | 0 | 16.67 ms | 34.10 ms | 6.30 ms |
| Steam Home | 1,799 | 0 | 16.67 ms | 18.28 ms | 5.64 ms |
| Simple native reference | 1,800 | 0 | 16.67 ms | — | — |

Components' recent core preparation p95 was 3.70 ms and renderer patch p95 was 1.07 ms. The bounded CPU phase samples also include post-scroll interactions; other screens have far fewer graph updates and their patch distributions include initial/new-popup mounting. These are not whole-event main-thread percentiles. Each example reported no runtime errors.

The test scrolls/reverses all vertical and horizontal scroll surfaces for 30 seconds per screen, sends real observed scroll-metrics handlers, uses the default remote image loader, and compares a simple native photo/text/button reference. Native reference images are local placeholders, so it is pacing context rather than complete content/behavior equivalence. Local opens/edits run after the scroll interval; the zero-gap scroll result does not include cold keyboard startup.

## Reproduction

Use one simulator build/test process at a time. Keep other CPU-heavy tasks idle during timing runs. Results and signing/build outputs stay in ignored `artifacts/` paths.

```sh
scripts/ios core-test
scripts/ios components-test
scripts/ios examples-test -configuration Release ENABLE_TESTABILITY=YES \
  DEBUG_INFORMATION_FORMAT=dwarf-with-dsym ENABLE_DEBUG_DYLIB=NO \
  -enableCodeCoverage NO -only-testing:ReloUIKitIntegrationTests \
  -only-testing:ExamplesAppTests/ExamplesAppTests

scripts/ios performance-test \
  -resultBundlePath artifacts/ios/performance-scroll.xcresult
scripts/ios test-attachments artifacts/ios/performance-scroll.xcresult \
  artifacts/ios/performance-scroll-attachments

RELO_PERFORMANCE_TESTS=1 scripts/ios examples-test -configuration Release \
  ENABLE_TESTABILITY=YES DEBUG_INFORMATION_FORMAT=dwarf-with-dsym \
  ENABLE_DEBUG_DYLIB=NO -enableCodeCoverage NO \
  -only-testing:ExamplesAppTests/ScreenPerformanceTests/testDownloadedScreenPreparation \
  -only-testing:ExamplesAppTests/ScreenPerformanceTests/testComponentsDialogFocusLatency \
  -only-testing:ExamplesAppTests/ScreenPerformanceTests/testNativeKeyboardFocusReference \
  -resultBundlePath artifacts/ios/performance-load-and-focus.xcresult

scripts/android test
scripts/android examples-test
```

The benchmark tests are opt-in and do not add two-minute scroll runs to ordinary tests. `ReloPerformance.enabled` or `RELO_PERFORMANCE_DIAGNOSTICS=1` enables counters, bounded CPU phase samples (512 per phase) and Instruments signpost events. It is disabled by default. JSON test attachments retain phase distributions, layout response timings, interval gaps and errors.

Focused regression tests assert zero work on equal inputs and repeated measurements, limited local-edit scope, keyed row reconfiguration, retained edits, RTL/font invalidation, scalar-sensitive equality, batching/effect ordering, live values after await, canceled-invocation cleanup, shared image cancellation, and release of a detached list/popup view tree.

## Acceptance status and remaining measurements

The simulator's Animation Hitches instrument is unsupported. CADisplayLink timestamp intervals can expose app run-loop pacing gaps; they cannot certify presented fps, GPU/render-server hitch ratios or tap-to-visible percentiles. Initial construction/mounting remains synchronous on the main actor after background syntax preparation and can exceed a frame interval. Loading during active transitions/scrolling, cold keyboard behavior and a fully matched native reference still need render-server/device evidence before calling the experience universally equivalent to native apps.

Keep the agreed gates: 60 Hz, normal total main-thread update p95 ≤5 ms, local visible response p95 ≤50 ms/p99 ≤100 ms, response-complete → interactive frame cold p95 ≤250 ms/warm p95 ≤100 ms, and zero recurring app-caused hitches during 30-second runs. CPU phases are reported separately; summing their percentiles does not establish the total-update gate. Loading-to-layout and dispatch-to-layout proxies do not establish the corresponding presented-frame gates.

All 34 Swift core tests, nine shared Swift component tests, 30 UIKit tests, eight examples integration tests and the three representative components/Airbnb/Steam UI flows passed. Android unit/module tests and all 38 connected examples tests passed. Android native frame pacing, full navigation memory trends and physical iPhone 16e acceptance remain pending. Large-feed virtualization should use the existing List contract; the current 218–307-node example graphs did not justify a protocol or rendering-framework rewrite.

## Local evidence

The initial assessment and raw traces are in `artifacts/ios/performance-assessment/`. Post-change artifacts are in `artifacts/ios/performance-after/`:

- `core-probe.json`: optimized core CPU diagnostic.
- `final-loading-attachments/`: response-to-layout distributions.
- `focus-sequencing-attachments/`: panel layout and keyboard focus timing.
- `final-acceptance.log`: UIKit and representative UI flows.
- `core-final3.log`, `components.log`, `android-tests.log`, `android-examples.log`: contract/component/platform checks.
- `final-pacing.json`: the final 30-second scroll and local interaction measurements; result bundle is `artifacts/ios/performance-final-pacing.xcresult`.
