# UIKit parity matrix

| Android capability | UIKit implementation | Evidence |
| --- | --- | --- |
| Strict envelope/JSON/XML and format 1 | shared Rust parsing through `ReloCore`, scalar-exact `JSONRecord` | core contract tests |
| Components, props, slots/fills, scoped output events | session expansion and boundaries | core + real-server mount tests |
| Expressions and command scripts | shared Rust engine through native facades | core and demo interaction tests |
| Staged update/reset/replace, keyed state | prepare-before-commit reconciliation | staged-update test |
| Busy/latest, queues, cancellation generations, close | session invocation ownership | lifecycle tests |
| Resource ceilings | source/depth/instance/value/work/time/queue checks | limit tests |
| Typed actions and native props | strict Codable bridge with literal origin | native-props tests |
| View/Row/Column/Overlay and flex utilities | patched native hierarchy and portable flex engine | geometry tests |
| Scroll, horizontal paging, `pageChange`, and `scrollTo` | one-subtree `UIScrollView` with native page snapping | renderer tests |
| Keyed List | `UICollectionView` cells with retained keyed logical nodes | list/lifecycle tests |
| Text/Button/editors/toggle/divider/progress | native UIKit controls | demo/UI tests |
| Image | bounded async ImageIO loader, memory cache, stale generations | image tests |
| Themes and state styles | semantic `RemoteTheme`, Dynamic Type, native states | appearance tests |
| Custom native views | inferred `Decodable` adapter, events, commands, teardown | Map/NativeRating |
| Illustrated map | deterministic drawing, pan, typed `fit` command | map walkthrough |
| Accessibility/editing | native labels/traits, model ordering, marked-text protection | editor tests |
| Attachment/containment lifecycle | one session attachment and child-controller containment | lifecycle tests |
| SwiftUI hosting | thin `ReloSwiftUI.RemoteView` wrapper | embedding screen/tests |
| Original eight backend templates plus component/reference demos | canonical shared backend and feature host models | baseline mount and feature-specific tests |

## Deferred design-only work

- Native SwiftUI renderer and SwiftUI custom-component registration.
- Arbitrary custom `UIViewController` registration.
- Multi-file source maps and a development inspector.
- Standalone remote Swift-package publication.
- iOS 16 runtime, physical-device, and iPad certification. The deployment target is iOS 16; current execution evidence is on the installed iOS 27 simulator.
