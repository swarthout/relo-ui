# Motion geometry and numeric-control audit — 1 November 2026

This audit follows the documentation demos' asymmetric capsule radius,
stepped border, and collapsing text during a `show` fade. The fixes are in the
renderers; the shared motion grammar, solver, and document contract are unchanged.

## Confirmed issues and repairs

| API / path | Root cause | Repair |
| --- | --- | --- |
| `transition-radius`, `rounded-full` | The browser interpolated toward the CSS sentinel `9999px`, rather than the visible radius. A small fraction of that distance already makes a circle. | Resolve radius targets and phase endpoints against measured bounds before interpolation; clamp sampled paint. |
| Capsule enter endpoints on UIKit and Android | Unmeasured `full` endpoints reached native paint as a sentinel. The deferred geometry path replaced the transition with a snap. | Resolve fixed/measured endpoints before sampling, or seed the measured radius once geometry becomes available. |
| Capsule radius after host resize | A previously resolved radius stayed tied to the old box. Reversing started beyond the new visible radius. | Refresh the measured radius when bounds change. |
| Browser `transition-border` and border phase endpoints | CSS border widths quantize to physical pixels and also alter the content inset. | Paint the animated stroke as a fractional inset shadow; retain independently authored outer shadows. |
| Android thin border motion | `GradientDrawable.setStroke(Int, ...)` discarded fractional physical pixels. The native paint path rounded every solver sample before drawing. | Use an antialiased float-width stroke inside the existing drawable bounds. |
| Retained opacity/transform exits with `show` | Shared layout correctly removed hidden nodes from flow, but renderers applied the resulting zero frames to the still-visible exiting subtree. | Keep prior presentation frames for a retained non-size exit and its descendants. Real size exits continue through shared layout. Fixed in browser, UIKit, and Android Views. |
| `translate-x-full`, `translate-y-full`, logical full translations | Browser measured targets did not refresh after a host resize without a document update. | Refresh measured transform targets during layout. |
| `enter:translate-inline-full` under scoped RTL | Browser phase endpoint resolution omitted the endpoint's logical-direction flag. | Resolve against the mounted node's effective direction. |
| Range `transition-value` with coarse steps | Assigning animation samples to the native input quantized every sample to `step`, and changed the value from which keyboard stepping starts. | Keep the native input at the logical destination; paint continuous fill and thumb offsets separately. |
| Range direct manipulation with `transition-value` | Controlled-model echoes animated while the pointer was dragging. | Snap accepted direct-manipulation updates; resume external target motion after release/cancellation. |
| Scrollbar `transition-value` | The browser allocated numeric motion channels but had no Scrollbar paint branch. | Paint the sampled thumb offset while preserving logical input/accessibility values, with direct-manipulation suppression. |
| Repainting retained/stationary chrome | Style resolution could restore raw authored values, while the motion paint cache incorrectly considered the previous sample already applied. | Invalidate sampled paint on dirty style updates. |

## Related paths checked

The browser regression suites also exercise removed `if` presentation clones,
reversals preserving editor identity, inert exits, policy changes during an exit,
Popup dismissal/reversal, fixed lifecycle size endpoints, padded collapse,
text crossfades, keyed lists, viewport paging, nested scrolling, dual Range
controls, and host resize. These paths did not require changes beyond the
shared repairs above.

Numeric presentation keeps accessibility at the accepted logical value. Animation
frames do not dispatch user change events. Meter continues to use its existing
native progress paint path; existing native Range/Scrollbar code already bypasses
motion while tracking.

## Verification

Reproductions were run before the fixes: the initial four browser cases failed;
additional resize/RTL and Range cases failed; Scrollbar had no sampled paint;
UIKit and Android capsule/retained-exit tests failed; Android's stroke pixel test
showed quantization.

Final browser verification passed all 63 motion/lifecycle cases across Chromium,
Firefox, and WebKit, including all 12 new cases in each engine. The broader
five-suite run passed 122 of 123 cases; a development-server reload interrupted
one Firefox setup, and the final lifecycle rerun passed that case. Web and docs
type checks, the documentation production build, five content/search/link checks,
and live checks of the rebuilt radius/border/fade demos also passed. UIKit's full
motion integration class passed all 19 cases. Android's final motion integration
class passed all 15 cases, including the fractional-stroke pixel regression.
Native tests sample multiple frames; the stroke assertion compares exact pixel
rows against the maximum number of images a whole-pixel stroke can produce.

The durable regression sources are:

- `web/tests/motion-geometry.spec.ts`
- `android/examples-app/src/androidTest/kotlin/com/relo_ui/examples/MotionRendererTest.kt`
- `ios/Tests/ReloUIKitTests/MotionIntegrationTests.swift`

Run the relevant suites from the repository root:

```sh
scripts/web typecheck
scripts/web test tests/motion-geometry.spec.ts tests/parity-controls.spec.ts tests/parity-lifecycle.spec.ts tests/shared-layout.spec.ts tests/advanced.spec.ts
scripts/android examples-test -Pandroid.testInstrumentationRunnerArguments.class=com.relo_ui.examples.MotionRendererTest
scripts/ios examples-test -only-testing:ReloUIKitIntegrationTests/MotionIntegrationTests
scripts/docs build
```

The browser tests use measured rectangles, intermediate paint samples, logical
control values, and retained element identity. Native tests verify intermediate
capsule radii, retained text frames, and Android rendered stroke pixels. Disposable
logs and screenshots are under ignored `artifacts/motion-*` and
`artifacts/website/` paths.

This is targeted regression coverage, not certification of every combination of
motion selectors, custom theme metrics, platform controls, or OS versions.
Physical-device frame pacing and the broader visual/accessibility release matrix
remain covered by the release gates in [motion verification](motion.md).
