# Animation studio

An offline animation gallery in the iOS Examples app. Open **Animation studio**
from **ReloUI examples**, then pick a page. Controls stay above the scrolling
examples so you can retarget an animation while inspecting any card.

Each page has a **Motion** menu (`System`, `Reduced`, `Off`) and **Reset**.
System honors iOS Reduce Motion. Reduced and Off snap to current targets in this
version. Reset restores the page's initial local state and cancels old motion.
Tap repeatedly while animations are moving to explore velocity-preserving reversal.

```sh
scripts/ios examples --screen animations
scripts/ios examples --screen animation-components
```

The gallery itself needs no network connection. The launch helper also starts the
backend for the other examples. Direct launch arguments work with an unavailable
backend; the UI tests use `--backend-url http://127.0.0.1:1` to verify this.

## API coverage

| Page | Interactive coverage |
| --- | --- |
| Springs & interruption | `spring`, `spring-fast`, `spring-soft`, `spring-bouncy`; response, damping ratio, mass, raw stiffness/damping; delayed starts, retargets, settings changes while moving, unchanged targets |
| Appearance transitions | `transition`, `transition-colors`, `transition-opacity`, `transition-radius`, `transition-border`, `transition-shadow`, `transition-none`; inherited text, background/border RGBA, bounded alpha, capsule corners, drawn border width and shadow strength |
| Transforms & direction | `transition-transform`; positive/negative physical X/Y and logical inline translation; measured `*-full` X/Y/inline; uniform and per-axis scale; positive/negative rotation; all five origins; LTR/RTL |
| Layout & reorder | `transition-size`, `transition-spacing`, `layout-position`, `layout-none`; measured `show` expansion, retained editing, explicit width/height with stable text crossfades, padding and X/Y gaps, keyed `For` and native `List` rows |
| Enter, exit & surfaces | `enter:` / `exit:` opacity, translations, scale, rotation, colors, radius, border, shadow, fixed dimensions; phase-specific springs/tween/duration/easing/delay; retained `show`, destructive `if`, fresh state after reinsertion, `RcDialog` and own-width `RcSheet` |
| Library & custom components | Default switch, three-state checkbox, radio, input, tabs, collapsible and accordion motion; `transition-value` on Meter, one/two-thumb Range and Scrollbar; immediate logical values and direct dragging; custom XML `MotionBadge` and native UIKit `MotionEmblem` |
| Timing, loops & policies | `tween`, Tailwind’s default 150 ms tween, `duration-N` including zero, all four easing curves, `delay-N`; `animate-spin`, `animate-pulse`, `animate-none`; selector precedence, `motion-none`; all six control-state prefixes; `motion-safe:` / `motion-reduce:`; scoped Theme policies and host session policy |

Numeric utility families are demonstrated with valid concrete values rather than
an exhaustive enumeration of every numeric suffix. Invalid combinations remain
validation errors, not selectable demo options. See the
[complete motion contract](../../docs/design/relo-ui-motion-design.md) for bounds and semantics.

## Authoring and custom components

The seven screen XML files and `DemoSection`, `MotionLane`, `MotionBadge` are
shared example sources. `bundle.py` uses the existing component CLI's dependency
resolver to include only the actual transitive library definitions. It writes
self-contained documents to ignored `artifacts/motion/demo/motion/`; both
`scripts/ios` and the Examples app's Xcode build phase rebuild them. No library
XML is copied into a platform-specific source tree, and there is no client import
or template-loader extension.

`ios/ExamplesApp/MotionDemoViewController.swift` registers `MotionEmblem`, an
ordinary `NativeViewAdapter`. It draws a vector emblem and exposes its label;
Relo animates the containing node's transforms. It has no frame clock or spring
solver. All motion parsing and physics continue to use canonical Rust.

## Validation

```sh
scripts/ios examples-test -only-testing:ExamplesAppTests/MotionDemoTests
scripts/ios examples-test -only-testing:ExamplesAppUITests/MotionDemoUITests
```

The integration checks load every bundle, mount at 320/402/768-point widths,
exercise the page controls and policies, and verify retained versus removed
state. UI tests launch every page offline, capture initial/scrolled screens,
check fixed controls and policy/reset actions, reveal the custom native view,
open/close the dialog and sheet, and navigate through the main gallery offline.
Screenshot attachments and logs remain under ignored `artifacts/`.

These demos are interactive examples, not a physical-device frame-rate benchmark.
