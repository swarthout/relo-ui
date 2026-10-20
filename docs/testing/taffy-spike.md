# Taffy and native measurement comparison

This is the historical phase-1 comparison. Retained Rust layout is now the
production path on all three platforms; current full-screen measurements and
validation are in the [release report](shared-renderer-release.md).

Date: 18 October 2026. Source: `f33f81d` on the architecture stack. This is a
comparison backend; live document rendering has not switched to it.

## Correctness and integration

The `relo-presentation` crate keeps Taffy behind Relo-owned styles and measurement
records. Four authored geometry cases are independently checked against real CSS
in Chromium, Firefox and WebKit: padded flex allocation, grid spans, percentage
width and RTL placement. Tests also cover native baselines, warm measurement
reuse, targeted intrinsic invalidation, failed probes, invalid styles/structure,
and wrapping under nesting depths 2, 8 and 32. The deep cases require at most eight
leaf probes at every tested depth.

Browser Wasm uses real DOM text measurements; UIKit uses UILabel and Android uses
TextView on their UI executors. Each verifies wrapping at 160 and 320 logical
units. The Wasm check also verifies zero warm probes and a fresh probe after
intrinsic invalidation. These are measurement integration checks, not interaction
or scrolling acceptance for the new backend.

An automatic root can size to native content. UILabel exposed that distinction
because its fitting width can be smaller than the proposed width. Viewport probes
therefore request `width: 100%` explicitly on all platforms. This avoids relying
on a particular platform measurer to accidentally make the root fill its surface.

Validation: Rust formatting, strict workspace Clippy and workspace tests passed;
15 focused browser tests passed across the three engines; one UIKit and one
Android native measurement test passed. The crate also compiles for Wasm, the
maintained Apple targets, and all four Android ABIs. Generated artifacts remain
under ignored directories.

## Fixed-geometry microbenchmark

Apple M4 host, release Rust, 1,000 samples, native emulator/simulator stopped and
other builds idle. `scripts/rust layout-bench 1000` verifies equal rectangles
before timing. These numbers compare different amounts of work: the old path is
two numeric solver calls with measurements already supplied; the new path owns a
tree and gathers a complete frame snapshot. Existing native numeric caches and
platform measurement/bridging are excluded.

| Workload | Nodes | Legacy numeric p95 µs | Taffy retained + snapshot p95 µs | Taffy cold + tree p95 µs |
| --- | ---: | ---: | ---: | ---: |
| Wide row | 201 | 10.542 | 52.708 | 172.833 |
| Calendar cells | 43 | 2.542 | 3.500 | 15.208 |

Warm Taffy performs zero intrinsic probes and changes zero frames, but still
visits 201/43 frames to collect snapshots. A solver replacement alone is not
demonstrated to be faster. The next retained-tree phase must expose changes and
avoid unchanged snapshots. The reason to continue evaluating Taffy is shared
tree orchestration and richer, testable layout semantics; end-to-end performance
remains a separate gate.

## Wasm payload cost

Same release/wasm-opt pipeline and compression settings as the existing SDK:

| Asset | Raw bytes | Gzip bytes | Brotli bytes |
| --- | ---: | ---: | ---: |
| Existing SDK Wasm | 1,338,085 | 502,196 | 375,983 |
| Separate Wasm with presentation probe | 1,678,489 | 625,260 | 466,279 |

The probe adds 90,296 Brotli bytes, approximately 24%. It includes both engines
and the probe interface, so it does not predict the final replacement size. It
is built separately and does not replace the default SDK asset. Probe SHA-256:
`4e34ab7e77a9807c4a36238eb953790cef2a3c986d900e7d9932cb09f7e6f110`.
Reassess size after removing superseded code; no size improvement is claimed.

## Android frame diagnosis

The existing gallery workload ran with release Rust, a debug test host, API 36
arm64 emulator, and the actual driver `Android Emulator OpenGL ES Translator
(Apple M4), OpenGL ES 3.0 (4.1 Metal - 91.7)`. The trace includes both the app
and instrumentation process, native view/gfx events, scheduling, and FrameTimeline.
It covers the whole workload, including startup, repeated interactions and
30-second scrolling. It is not a precisely isolated scroll-only distribution.

| Trace operation | Samples | p95 ms | Maximum ms |
| --- | ---: | ---: | ---: |
| Main-thread Choreographer#doFrame | 2,686 | 4.198 | 60.796 |
| Main-thread measure | 396 | 4.123 | 58.065 |
| Main-thread layout | 395 | 1.369 | 3.907 |
| RenderThread DrawFrames | 1,006 | 14.822 | 40.551 |
| RenderThread dequeueBuffer | 473 | 19.026 | 40.075 |

These operations overlap and have different sample populations; do not add their
percentiles. Buffer acquisition/presentation waits are significant. This is
evidence against attributing the emulator's scrolling delay solely to layout;
it does not prove a particular GPU bottleneck or physical-device behavior.
FrameTimeline contains many prediction-error categories and some app and
SurfaceFlinger deadline misses. Physical devices and GPU execution measurements
are still needed for acceptance. See
[Perfetto FrameTimeline documentation](https://perfetto.dev/docs/data-sources/frametimeline).

The paired traced workload had zero reported errors and a scroll callback
interval p95 of 66.67 ms, versus 1.39 ms p95 main-thread CPU between callbacks.
Tracing changes the workload. The live renderer is unchanged; this is not an
optimization result or a replacement for the prior 83.33 ms diagnostic baseline.

## Reproduction and evidence

```sh
scripts/rust layout-bench 1000
scripts/web layout-probe
RELO_LAYOUT_PROBE=1 scripts/web test layout-css.spec.ts layout-probe.spec.ts
```

For tracing, first build/install the examples and instrumentation APKs, boot with
`RELO_ANDROID_GPU=host scripts/android start relo-api36 --window`, and configure
backend forwarding. Start the bounded trace immediately before the workload:

```sh
scripts/android adb shell perfetto --txt -c - \
  -o /data/misc/perfetto-traces/relo-gallery.perfetto-trace \
  --background-wait < fixtures/performance/android-gallery.pbtxt
scripts/android adb shell am instrument -w -r \
  -e class com.relo_ui.examples.ScreenPerformanceTest \
  -e reloPerformance 1 -e reloScreen components-controls \
  com.relo_ui.examples.test/androidx.test.runner.AndroidJUnitRunner
# Stop the returned trace PID, or let its 120-second bound finish, then pull it.
```

Use an isolated backend for repeated diagnostic runs: the normal demo server has
a bounded session count. This run used `scripts/backend serve --port 8094` and
temporarily reversed the emulator's port 8080 to host 8094, restoring normal
forwarding afterward. The user's existing backend and preview were left intact.
Gradle may uninstall its instrumentation APK after connected tests; explicit
installation is needed before a direct `am instrument` run.

Analyze with the official Perfetto trace processor and the checked-in
`fixtures/performance/android-gallery.sql`; it normalizes per-frame names before
computing percentiles. Raw evidence is ignored:

- `artifacts/rust/layout-comparison.json`
- `artifacts/web/layout-probe-sizes.json`
- `artifacts/web/layout-probe-confirmation.log`
- `artifacts/ios/layout-probe-explicit-width.xcresult`
- `artifacts/android/layout-probe-confirmation.log`
- `artifacts/android/performance/gallery-host-layout-baseline.perfetto-trace`
- `artifacts/android/performance/gallery-host-trace-summary.csv`
- `artifacts/android/performance/gallery-host-traced.json`

Full-screen gallery/Airbnb/Steam measurements on the new renderer, constrained
native custom controls, allocation/RSS analysis, and physical input/presentation
acceptance remain migration gates. The managed Taffy tree is a working comparison
implementation; choosing its final storage integration remains provisional.
