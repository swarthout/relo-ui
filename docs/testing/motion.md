# Motion verification — 11 October 2026

Rust motion is integrated directly with UIKit and Android Views. This records
local correctness and host solver measurements, not a physical-device frame-rate guarantee.

| Check | Evidence |
| --- | --- |
| Rust formatting, Clippy, tests | `scripts/rust test`: shared fixtures, damping regimes, analytical samples, bounds, momentum, settings changes, loops, tween velocity, colors and resource limits |
| Swift core | `scripts/ios core-test`: 37 tests pass; shared motion fixture ABI and lazy ternary expressions included |
| Android core/SDK unit suites | `scripts/android test`: pass; host JNI loads the same canonical Rust implementation |
| Shared components | `scripts/ios components-test`: 9 tests pass, including all 409 exports |
| UIKit simulator integration | `scripts/ios examples-test -only-testing:ReloUIKitIntegrationTests`: 40 tests pass, including ten motion cases |
| Android API 36 emulator | Motion, ViewRenderer, FlexRenderer, ComponentsRenderer and FragmentLifecycle classes: 27 tests pass, including seven motion cases |
| Android release packaging | `scripts/android release`: R8 and release packaging pass; JNI symbols have consumer keep rules; all four ABI libraries build at API 24 |
| Apple linking | Generated XCFramework contains iOS arm64, arm64/x86_64 simulator, and host Mac slices; app links on simulator at iOS 16 minimum |

Native motion checks cover prop retargeting and stable node identity, real panel
height and reversal, policy snapping, reset/reattachment, stale popup completion,
keyed position movement, inert removal and fresh reinsertion, failed preparation,
inherited foreground repaint order, presence-only opt-in, offscreen loop pause/resume,
loop removal cleanup, and no document/style work in the UIKit frame loop. Existing renderer suites cover
editing, accessibility, containment, RTL, layout and lifecycle regression behavior.

The broad Android run initially hit the demo backend's ephemeral session limit.
Restarting that test backend and repeating the broad checks passed. Motion-specific
checks also passed independently. No runtime change was needed for that failure.

## Release solver benchmark

`scripts/rust motion-bench` runs 3,600 synthetic 120 Hz frames, periodically
retargeting active channels, and asserts zero heap allocations inside the batch.
Measurements below are from this arm64 Mac; they exclude native paint/layout,
compositing, network/document preparation, and device scheduling.

| Scene | Channels | p95 | Maximum | Sampling allocations |
| --- | ---: | ---: | ---: | ---: |
| Scalar interactions | 240 | 0.003500 ms | 0.010875 ms | 0 |
| Appearance with color projection | 840 | 0.011084 ms | 0.022625 ms | 0 |
| Channel budget | 1,024 | 0.006750 ms | 0.036875 ms | 0 |

Logs and benchmark JSON are under ignored `artifacts/motion/`. A frame uses
one Rust batch and native presentation writes, with no JSON/expression/document
work. The callback stops at rest. Size/spacing remain opt-in because native
layout has a real cost; measured panel children are reused during expansion.

An earlier run during concurrent native builds recorded a 14.148333 ms maximum
wall-clock sample (p95 stayed below 0.020 ms). Raw reports are disposable; reproduce them with `scripts/rust motion-bench`. Host scheduling can dominate an individual
measurement; these figures are not a real-time guarantee.

## Remaining release gates

Profile complete scenes on physical iOS/Android hardware at 60 and 120 Hz using
Instruments/Perfetto, including native allocation and layout costs, thermal load,
rapid retargets, scrolling/recycling and teardown memory. Run the per-family motion
visual/accessibility matrix in light/dark mode, RTL, large text and varied widths.
Simulator/emulator results and host timings cannot establish absence of device
jank. Prebuilt SDK distribution/publication is not part of this source change.
