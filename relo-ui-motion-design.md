# ReloUI animations and transitions

Status: approved API, implemented in shared Rust with UIKit/Android adapters; physical-device performance validation remains outstanding.
Date: 11 October 2026
Platforms: Android Views, hosted by Compose; UIKit, hosted by SwiftUI.

Motion uses the same `class` / `bind-class` surface as styling.
Changing a prop or a class changes the target; the native renderer animates the
visual result. Application state remains authoritative throughout the animation.
Continuous visual properties use real springs that retain their current value
and velocity when interrupted: movement, colors, opacity, shape, and supported
layout/value channels. Defaults are exactly critically damped. Relo UI Components
ship with restrained motion based on the registry's pinned shadcn/ui reference.
Wave is the reference for broad spring coverage and the response/damping-ratio model.

The user approved implementation on 11 October 2026, then specified that Rust is canonical. This document records the API and intended behavior; the implementation notes below distinguish validation evidence and remaining release gates. It supplements [the technical design](native-ui-technical-design.md) and [the component design](relo-ui-components-design.md).

## 1. Confirmed requirements

The following choices were confirmed during this design discussion:

- Include prop/style transitions, enter/exit, layout/reorder motion, and component
  polish. Defer new drag/gesture physics, shared-element navigation, and timelines.
- Default to physics for as many continuous properties as is reasonable, including
  colors and opacity. Use exactly critically damped defaults; this supersedes the
  earlier eased-color/opacity choice.
- Reference Wave's Swift spring animation model and velocity-preserving retargeting.
- Ordinary nodes opt in. Library components include tasteful motion by default.
- Support global reduced-motion and off policies, honoring platform preferences.
- Accordion/collapsible expansion moves surrounding content continuously.
- Include spring presets, response/damping-ratio tuning, optional raw physical
  overrides, lifecycle style variants, and existing spin/pulse. Defer arbitrary
  keyframes and custom timelines.
- Add pure conditional expressions so boolean-controlled components can select
  classes while keeping stable native nodes.
- Support both platforms with the same XML, behavior, and fixtures.
- Implementation approval was given after reviewing this proposal.

The following presets and utilities are implemented by the canonical Rust compiler.

## 2. Existing foundations and references

Before this change, the runtime already had reactive class strings, strict class validation,
control-state variants, stable keyed identity, staged render commits, scoped Theme,
retained Popup content, and native spin/pulse effects. It did not have a general
transition engine. Android wrote alpha directly in `ViewStyling.kt`; UIKit does
the same in `Renderer.swift`. The pulse implementations also had
different waveforms; this change establishes a shared recipe.

Several component definitions replaced visual nodes when state changed. For
example, RcSwitch had separate `if` branches for the two track/thumb positions.
Smooth retargeting requires one stable track and thumb instead. Accordion content
used `show` without height motion; its chevron did not rotate.

Use these references for different aspects:

| Reference | Adopt for Relo |
| --- | --- |
| [Tailwind transitions](https://tailwindcss.com/docs/transition-property) and [duration](https://tailwindcss.com/docs/transition-duration) | Small utility families, useful defaults, millisecond suffixes, explicit opt-in |
| [Motion transitions](https://motion.dev/docs/react-transitions) and [spring values](https://motion.dev/docs/spring-value) | Physics springs, current-value/current-velocity retargeting, target-driven behavior |
| [Motion layout](https://motion.dev/docs/react-layout-animations) and [presence](https://motion.dev/docs/react-animate-presence) | Separate layout movement from authored transforms; separate visual exit from tree removal |
| [Wave spring model](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Spring.swift), [animator](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/SpringAnimator.swift), and [typed interpolation](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Internal/SpringInterpolatable.swift) | One spring model for scalar/vector/color properties, independent response and damping ratio, retained current values and velocities |

Tailwind's default transition is 150 ms with cubic-bezier `(0.4, 0, 0.2, 1)`.
Relo keeps that as the explicit `tween` fallback, rather than the default engine.
Motion distinguishes velocity-aware physics
springs from duration-based springs; Relo uses physics springs and does not add
a second duration/bounce spring model. These are design references, not a CSS
or Motion compatibility layer. [Tailwind default](https://tailwindcss.com/docs/transition-property),
[Motion spring models](https://motion.dev/docs/react-transitions).

Wave's source was reviewed at commit
[`27b7e1d2d42b8a4f56d9e84213910b0441c8b810`](https://github.com/jtrivedi/Wave/commit/27b7e1d2d42b8a4f56d9e84213910b0441c8b810).
It springs alpha, background/border colors, corner radius, border width, and
shadow properties as well as position/size/transforms. Its generic color path
updates RGBA values and their velocities independently. Adopt that breadth and
property ownership, not an iOS-only dependency or a normalized progress animation
that loses a property's velocity when its destination changes.
[Wave view properties](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/AnimatableUIViewProperties.swift),
[Wave layer properties](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/AnimatableCALayerProperties.swift),
[Wave color stepping](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Internal/SpringInterpolatable.swift).

The component reference remains `base-nova`, neutral, at shadcn commit
[`0132174664c07d41262fb51012d0cc782e458e6c`](https://github.com/shadcn-ui/ui/commit/0132174664c07d41262fb51012d0cc782e458e6c),
already recorded in `components/registry/index.json`. Read the preset CSS together
with component source: the preset supplies many of the motion classes. In that
snapshot, Dialog uses a fade and 95% scale with a 100 ms duration; Sheet combines
150 ms backdrop fading with 200 ms panel movement and a small edge offset.
[Preset CSS](https://github.com/shadcn-ui/ui/blob/0132174664c07d41262fb51012d0cc782e458e6c/apps/v4/registry/styles/style-nova.css),
[Sheet source](https://github.com/shadcn-ui/ui/blob/0132174664c07d41262fb51012d0cc782e458e6c/apps/v4/registry/bases/base/ui/sheet.tsx).

Preserve that restrained visual language while replacing finite appearance and
movement timing curves with interruptible springs. Relo's response and spring
parameters below are native adaptations, not exact upstream values.

## 3. API at a glance

```xml
<!-- Existing state styling; animate its resolved colors and opacity. -->
<Button title="Save"
        class="button-prominent transition disabled:opacity-50"
        bind-enabled="data.canSave" />

<!-- Moving targets come from ordinary bound classes. -->
<View bind-class="'w-4 h-4 rounded-full bg-accent transition-transform ' +
                  (data.enabled ? 'translate-x-5' : 'translate-x-0')" />

<!-- Visibility endpoints use ordinary style utilities. -->
<Column show="data.detailsVisible"
        class="enter:opacity-0 exit:opacity-0 enter:translate-y-2 exit:translate-y-2">
  <Text text="Details" />
</Column>

<!-- Retained expansion animates real height, including surrounding layout. -->
<Column show="data.expanded"
        class="transition-size overflow-hidden enter:h-0 exit:h-0">
  <Text bind-text="data.description" />
</Column>

<!-- Keyed siblings move to their new layout positions. -->
<Column class="gap-2">
  <For each="item" in="data.items" key="item.id">
    <Text bind-text="item.title" class="layout-position" />
  </For>
</Column>
```

No `Motion` component, `animate` prop object, script animation command, animation
completion event, or per-frame data binding is needed. Existing `class` versus
`bind-class` mutual exclusion and template-root forwarding remain unchanged.
`enter:` and `exit:` are Relo lifecycle variants; they are not Tailwind utilities.

### Small expression extension for stable nodes

The examples use the confirmed addition `condition ? whenTrue : whenFalse`.
Today's expression language has no conditional operator; boolean-controlled
component recipes often work around that limitation with alternate `if` nodes.
Keep this addition general and pure, so it works in any existing `bind-*` expression
without creating an animation-specific binding language.

The condition must be boolean. Evaluate only the selected arm, with no coercion
or side effects; the result retains that arm's JSON type. Both arms are parsed
and participate in static name/dependency analysis. Give the operator precedence
below `??` and right associativity. For example, `a ? x : b ? y : z` means
`a ? x : (b ? y : z)`. No changes to statement `if`, writes, actions, or loops
are supported. A selected invalid class/prop still fails the existing staged
render validation. Grammar and short-circuit fixtures are required on both cores.

## 4. Transition utilities and defaults

### Selecting properties

| Utility | Visual channels selected when their targets change |
| --- | --- |
| `transition` | Foreground/background/border colors, opacity, translation, scale, rotation, corner radius, border width |
| `transition-colors` | Supported foreground/background/border colors |
| `transition-opacity` | Opacity |
| `transition-transform` | Translation X/Y, scale X/Y, rotation |
| `transition-radius` | Resolved corner radius |
| `transition-border` | Border color and drawn border width |
| `transition-shadow` | Strength of the existing portable shadow recipe |
| `transition-size` | Measured width/height; real layout, explicitly opted in |
| `transition-spacing` | Resolved padding edges and container X/Y gaps; real layout, explicitly opted in |
| `transition-value` | Numeric presentation of Meter, Range, and Scrollbar |
| `transition-none` | Disable ordinary target transitions on this node |

One transition selector wins, using existing source-order rules. For example,
`transition-colors transition-transform` selects transforms. Use `transition`
when both are wanted. The selector applies after state variants, recipes, scoped
tokens, and invocation overrides resolve; it does not animate raw class strings.

Default `transition` includes inexpensive continuous appearance and transform
channels; dimensions, layout position, shadow, padding/gap, and numeric control
values use explicit selectors. Text/font metrics, scrolling, image sources, and
content replacement remain immediate. Omit
`transition-all` in the first version: its meaning would expand unpredictably as
new native properties appear. Explicit `transition-size` and `layout-position`
make expensive or visually disruptive work visible at the call site.

### Property coverage and reasonable boundaries

The same physics applies to every supported continuous channel, regardless of
which selector enables it. A property need not be cheap enough for `transition`
to be eligible for the spring system.

| Property family | Spring representation and native implications |
| --- | --- |
| Translation, scale, rotation, layout position | Scalar components; compositor-backed transforms |
| Opacity | Bounded scalar in 0..1; includes panels, backdrops, and indicators |
| Foreground/background/border colors | Four-component premultiplied linear-sRGB value and velocity; cached native paints/layers |
| Corner radius | Nonnegative logical-unit scalar, limited by presented bounds; includes the resolved capsule target |
| Border width | Nonnegative logical-unit scalar for drawn chrome; border drawing must not alter content allocation or hit-target size |
| Width/height | Measured numeric allocation; explicit size animation moves parent flow |
| Padding and X/Y gaps | Nonnegative logical-unit scalars; explicit spacing animation runs affected layout |
| Shadow | Bounded scalar strength for the existing `shadow-none`↔`shadow-sm` recipe; native shadow/elevation mapping |
| Meter/Range/Scrollbar visual value | Normalized scalar(s), independently of committed logical props |

Do not add raw native shadow-color/blur/offset props solely to match Wave's full
CALayer API. Spring the shadow recipe Relo already exposes: strength 0 is none,
strength 1 is small. UIKit maps strength into its cached shadow recipe and path;
Android maps it into native elevation. Retarget the scalar strength and preserve
its velocity. The resulting native shadow shapes may differ, as they already do.
No bitmap blur regeneration or offscreen snapshot per frame is permitted.

Typography recipes, font size/weight, line breaking modes, content strings,
image assets, icon paths, visibility/enabled/selected semantics, layout direction,
and flex arrangement are discrete or editing-sensitive inputs, so they do not
become interpolated props. Their resulting measured size/position can animate
where explicitly enabled. Min/max constraints and accessible touch-size limits
apply immediately and constrain animated geometry. Native editing/scrolling and
direct manipulation remain directly responsive; springs do not add finger lag.

### Timing and physics

| Utility | Meaning |
| --- | --- |
| `duration-N` | Explicit tween duration in milliseconds; default 150 |
| `delay-N` | Initial delay for a newly started finite channel; default 0 |
| `ease-linear`, `ease-in`, `ease-out`, `ease-in-out` | Explicit tween curve; default `ease-in-out` |
| `spring`, `spring-fast`, `spring-soft`, `spring-bouncy` | Spring preset for every selected continuous property; default `spring` |
| `spring-response-N` | Undamped period in milliseconds, not a completion deadline |
| `spring-damping-ratio-N` | Relative damping; default 1, exactly critically damped |
| `spring-stiffness-N`, `spring-damping-N`, `spring-mass-N` | Advanced physical overrides; `spring-damping` is the raw coefficient, not the ratio |
| `tween` | Explicit duration/easing engine for the same selected property channels |
| `motion-none` | Disable all Relo motion on this node: transitions, presence, layout, and loops |

All supported continuous channels default to a spring, including opacity, colors,
borders, radii, and explicit shadow/spacing/size/value channels. There is no automatic
split between appearance tweens and geometry springs. `tween` is a deliberate
opt-in for effects that need fixed timing. The last engine/preset wins; explicit
physical utilities override the chosen preset independent of their order relative
to the preset.

Frequency has one effective override: the last of `spring-response-N` or
`spring-stiffness-N`. Damping has one effective override: the last of
`spring-damping-ratio-N` or `spring-damping-N`. Mass has its own last assignment.
Convert the final settings to one canonical `(mass, stiffness, dampingCoefficient)`
tuple before driving any channel; there are not two spring engines. If response,
stiffness, or mass changes without an explicit raw damping coefficient, recompute
the coefficient from the selected damping ratio. Changing speed therefore keeps
the default exactly critical. A raw coefficient intentionally overrides that rule.

`duration-*` and `ease-*` require effective `tween` in their base/phase settings;
spring-only settings on an effective tween are also errors. Do not silently ignore
a duration or silently switch a spring to tween. Use `spring-response-300` to tune
spring responsiveness, `tween duration-300` for a fixed 300 ms animation, and
`motion-none` to disable every channel. `tween duration-0` is immediate.

Proposed curves are linear; ease-in `(0.4, 0, 1, 1)`; ease-out `(0, 0, 0.2, 1)`;
ease-in-out `(0.4, 0, 0.2, 1)`. Proposed spring presets are:

| Preset | Response | Damping ratio | Mass | Intended feel |
| --- | ---: | ---: | ---: | --- |
| `spring` | 280 ms | 1 | 1 | Responsive, exactly critically damped |
| `spring-fast` | 200 ms | 1 | 1 | Fast feedback/fades, exactly critically damped |
| `spring-soft` | 400 ms | 1 | 1 | More gradual, exactly critically damped |
| `spring-bouncy` | 320 ms | 0.75 | 1 | Small visible overshoot; explicit opt-in |

Response is the period of the undamped system, as in Wave; it is not settling
duration. Smaller response means a faster spring. Wave's named non-interactive
default uses ratio 1 and response 0.82 seconds; Relo's 280 ms response is
a deliberately faster starting point for compact controls. Numeric responsiveness
requires device tuning before release; critical damping is a requirement, not a
tuning approximation. [Wave response/defaults](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Spring.swift).

Critically damped means no oscillation in the zero-velocity step response. A
retargeted spring can still pass its new target or initially travel away from it
because it retains momentum. Do not reset velocity to enforce a misleading
"never overshoots" promise. Preserve momentum except at actual valid-range
boundaries. All presets except explicitly bouncy ones have ratio 1 on both
platforms; platform-specific interpretations are not permitted.

```xml
<View bind-class="'w-6 h-6 bg-accent transition-transform spring-bouncy ' +
                  (data.active ? 'scale-110' : 'scale-100')" />

<View bind-class="'w-6 h-6 bg-accent transition-transform spring-response-240 ' +
                  'spring-damping-ratio-1 ' +
                  (data.active ? 'translate-x-8' : 'translate-x-0')" />

<!-- Colors retain RGBA component velocities when the target changes. -->
<View bind-class="'w-6 h-6 transition-colors spring-fast ' +
                  (data.active ? 'bg-accent' : 'bg-surface')" />

<!-- Appearance uses the default critical spring as well. -->
<View bind-class="'w-12 h-12 bg-accent transition ' +
                  (data.active ? 'rounded-full opacity-100' : 'rounded-sm opacity-50')" />

<!-- Layout and paint costs remain explicit; both still use critical springs. -->
<Column bind-class="'transition-spacing ' + (data.expanded ? 'p-4 gap-4' : 'p-2 gap-2')">
  <Text text="Details" />
</Column>
<View bind-class="'w-12 h-12 bg-surface transition-shadow ' +
                  (data.raised ? 'shadow-sm' : 'shadow-none')" />

<!-- Advanced stiffness changes still derive critical damping by default. -->
<View class="w-6 h-6 bg-accent transition-transform spring-stiffness-600" />

<View bind-class="'h-1 bg-accent transition-size tween duration-200 ease-out ' +
                  (data.wide ? 'w-24' : 'w-12')" />
```

Numeric suffixes use finite decimal values, not executable expressions or CSS
arbitrary-value brackets. Duration is an integer in 0..10,000 ms; delay is an
integer in 0..1,000 ms. Response is an integer in 100..2,000 ms; damping ratio
is 0.1..2. Raw stiffness is 1..50,000, raw damping coefficient 0.1..2,000, and
mass 0.1..10. Zero-response shortcuts, zero damping, and infinite finite animations
are rejected; snapping uses the normal motion policy. Hosts may tighten bounds.

### Transform values

Add a small portable transform vocabulary:

| Utilities | Units/default |
| --- | --- |
| `translate-x-N`, `translate-y-N`, negative forms such as `-translate-y-2` | Existing spacing scale: N × 4 logical units; default 0 |
| `translate-x-full`, `-translate-x-full`, and matching Y forms | ±100% of the node's own measured dimension |
| `scale-N`, `scale-x-N`, `scale-y-N` | Percentage, default 100; range 0..200 |
| `rotate-N`, `-rotate-N` | Degrees, default 0; range -360..360 |
| `origin-center`, `origin-top`, `origin-bottom`, `origin-left`, `origin-right` | Transform pivot; default center |

Translation uses the existing numeric spacing grammar and physical X/Y axes;
RTL component recipes choose the direction explicitly. Full-size translation
retargets when measured size changes. Rotation follows the authored numeric path,
not implicit shortest-angle wrapping. Animating 0 to 360 is one full revolution.

Transforms do not alter layout size or minimum accessible touch targets. Native
hit testing must follow the presented transform while the logical control state
remains current. Decorative child motion must not shrink a parent press target.

## 5. Prop updates, interruption, and ownership

A prop update first passes the existing complete-batch validation and native
commit rules. The committed logical value changes immediately. Only the eligible
native visual channel moves over time. No spring position is written into
`data`, `props`, local state, or a writable host binding.

On the first ordinary mount, resolved values are applied immediately. Transitions
run on subsequent changed targets. An unrelated rerender or an unchanged target
does not restart an animation. Explicit `enter:` is the way to request motion on
first appearance. Image loading or text changes may alter measured size; a node
with `transition-size` can then retarget its size without inventing a content fade.

For each spring property, retain current scalar/vector value, velocity, target, physical
parameters, and generation. When the target changes, sample the old trajectory
at the commit time and start the new trajectory at that value and velocity.
Never snap to the previous endpoint, reset velocity, queue the new target, or
wait for completion. This applies equally to opacity, colors, borders/radii,
shadow strength, spacing, size, and numeric control channels, not just transforms.
For a color, preserve the four component velocities rather than creating a new
0→1 progress spring between old/new color endpoints. Switching physical parameters
preserves value and velocity.
Switching spring/tween preserves value; tween velocity continuity is not promised.

For a tween, retarget from the current presented value using the new duration
and curve. This guarantees value continuity, but may change velocity. It is an
explicit fixed-timing alternative, not the default for colors or opacity.

Delay applies once when an idle channel starts. During the pending delay, target
changes replace the pending target without extending the deadline. Once moving,
retarget immediately without reapplying delay. Unchanged destinations and
configuration-only updates do not restart a pending delay.

Removing a transition selector settles its affected channels to the latest
target. Adding a selector alone does not animate a previously applied value.
If a target and selector change together, the incoming selector governs the
change. A failed update leaves the old trajectory running toward its last valid
target. Motion configuration is validated before any visual mutation.

### Numeric native props

```xml
<Meter bind-value="data.progress" min="0" max="100" label="Upload"
       class="transition-value" />
```

`transition-value` animates Meter's displayed fill, Range's displayed thumb/track,
or Scrollbar's displayed thumb position. It does not interpolate their JSON prop
records. Accessibility exposes the accepted logical value immediately, and no
programmatic animation frame emits `change`.

Range dragging and Scrollbar dragging stay directly under the user's finger.
An accepted user update and its controlled-model echo are applied immediately
without spring lag. Changed external targets can animate after direct manipulation
ends. Existing gesture cancellation/arbitration semantics remain authoritative;
this proposal adds no inertia or new gesture event surface.

Meter `null` switches to its existing indeterminate presentation immediately;
there is no numeric interpolation from/to null. Bounds changes normalize the new
visual target and clamp it to valid geometry. Other prop types, arbitrary custom
native props, text editing, selection ranges, focus, scroll commands, and paging
are outside `transition-value`.

## 6. Enter, exit, and retained visibility

`enter:` defines the visual starting override on appearance. Animate from that
override to the current resolved style. `exit:` defines the visual destination
on disappearance. Unspecified properties keep their current resolved target.
The mere presence of lifecycle style variants opts those properties into motion;
an ordinary transition selector is not required and does not filter them.

Allow lifecycle variants on opacity, transforms, radius, border color/width,
foreground/background colors, shadow strength, and fixed width/height endpoints.
These use the same spring channels as ordinary target changes. Keep spacing
changes outside lifecycle buckets; collapse allocation already includes padding.
Allow phase-specific delay, spring preset/parameters, and explicit tween settings.
Reject content, layout arrangement, fonts, control state changes, looping
animations, and arbitrary props in lifecycle buckets. This keeps presence cheap
and predictable. Phase settings override base motion settings for that phase.

```xml
<Column if="data.hasNotice"
        class="p-4 bg-surface rounded-card
               enter:opacity-0 enter:translate-y-2
               exit:opacity-0 exit:-translate-y-2
               spring-fast">
  <Text bind-text="data.notice" />
</Column>
```

`show` continues to retain the instance and its state. Hiding removes semantics,
interaction, and focus immediately, then completes any visual exit before the
native view becomes fully hidden. Showing before exit completes retargets the
same native channels from their current value/velocity; it does not replay enter
from scratch. Updates while fully hidden store the latest target without running
invisible animations.

`if`, key/type changes, and list item removal still destroy logical state, tasks,
refs, and handlers at commit. The renderer may retain an inert visual subtree
just long enough to finish exit. It is not a mounted component and cannot emit
events or accept service results. This preserves the existing identity contract.
Reappearance creates fresh logical state; a matching exiting visual can supply
initial channel values to the new presentation, without reviving the old state.

| Change | Logical behavior | Visual behavior |
| --- | --- | --- |
| `show` true → false | Retain state; end focus and suppress interaction/accessibility | Run exit, then hide |
| `show` false → true during exit | Same logical instance | Reverse/retarget current trajectory |
| `if` true → false / keyed item removed | Destroy logical instance immediately | Optional bounded inert exit |
| Key/type change or reparenting | New logical identity | Old exit and new enter may overlap |
| Reset, replace, detach, close | Existing lifecycle rules | Cancel motion and release exits immediately |

For removed nodes, final layout excludes the node immediately; its inert exit is
drawn at its last presented position in a renderer-owned overlay. It does not
retain a hidden layout slot. Size-based exit is supported for retained `show`
content, not removed `if`/List content; reject removal-only `exit:h-*` / `exit:w-*`
requests. Use `show` for an actual collapsible panel.

An ancestor exit owns its visual subtree. Descendant exit recipes may run inside
that same retained subtree, but never create duplicate overlays. Release it when
its finite channels finish or the safety deadline expires. Offscreen recycling
is not disappearance: it must not fire enter/exit or retain virtualized cells.

`transition-none` only disables ordinary target transitions; it does not disable
explicit lifecycle, layout, or loop requests. `motion-none` overrides every
mechanism on the node, including lifecycle variants forwarded from a definition.
It is local, as ordinary classes are; subtree policy is specified in Section 9.

### Popup

Popup's controlled `value` supplies the same visible/hidden lifecycle boundary.
Its motion classes address the presented panel, not the invisible mounting host.
This routing is specific to motion; existing non-motion Popup class behavior is
unchanged. A popup with lifecycle motion also gets a renderer-owned backdrop
opacity spring using the panel's effective spring settings; no separate fade
engine or new backdrop component is required. An explicit `tween` instead applies
the chosen fixed timing to both panel and backdrop.

```xml
<Popup value="true" mode="modal" label="Edit profile"
       class="enter:opacity-0 exit:opacity-0 enter:scale-95 exit:scale-95 spring-fast">
  <Column class="p-4 bg-surface rounded-card">
    <Text text="Edit profile" />
  </Column>
</Popup>
```

Closing disables panel interaction/accessibility and returns focus once under
the existing policy; it does not wait for a spring. A fading modal backdrop may
remain an inert input shield until exit completes, preventing tap-through.
Reopening retargets the retained presentation. Stale exit completion must not
remove a reopened popup, restore stale focus, or affect a newer modal generation.
Keep controller containment, anchor validity, keyboard avoidance, and detents in
the existing Popup adapter. Existing direct gestures keep their current behavior.

## 7. Size transitions and layout movement

### Real size for expanding panels

`transition-size` interpolates resolved numeric width/height, including changes
between fixed, fractional, and intrinsic sizes. Resolve both endpoints through
native measurement; never interpolate a literal `auto` string. An omitted height
remains the normal intrinsic-height target. No new height prop is required.

For `show` with `enter:h-0 exit:h-0`, measure the natural subtree height at the
actual width, then animate its allocated height between zero and that target.
The allocation includes padding; closing must not leave a padded empty strip.
Clip to the animated extent with `overflow-hidden`. Children keep their natural
geometry, rather than being vertically scaled. Parent flow and scroll content
extent follow the animated allocation, so neighboring content moves continuously.

Content measurement is cached. During a height-only transition, reuse child
measurements and invalidate only the affected allocation and ancestor layout.
Changed content, width, font scale, or constraints invalidate the relevant cache
and retarget from current height/velocity. Width transitions measure text against
the current allocated width on each changed constraint, including current padding
and flex allocation. A destination-width cache cannot stand in for current
constraints. These transitions must be profiled; they are deliberately opt-in.
`transition-spacing` applies the same spring math to padding edges and X/Y gaps
resolved through the existing source-order/RTL rules. Reuse measurements when
available width is unchanged; remeasure only affected children when animated
padding/gaps alter their constraints. Cache native paints and shadow paths during
concurrent appearance changes. No child/subtree template evaluation occurs per
frame. Real layout cost remains explicit and must meet the device performance gates.
Preserve keyed scroll-anchor policy during size/spacing changes; do not animate scroll
offset as an accidental side effect.

#### Text reflow and platform guidance

Apple's [Motion HIG](https://developer.apple.com/design/human-interface-guidelines/motion)
calls for purposeful, brief feedback that can be interrupted. It does not prescribe
a text-wrapping animation. Apple's [content interpolation API](https://developer.apple.com/documentation/swiftui/contenttransition/interpolate)
can interpolate matching glyphs in an unchanged string and uses opacity for changes
that cannot be interpolated. This is a content transition, not an automatic rule for
UILabel resizing.

Android documents [TextView resize popping](https://developer.android.com/develop/ui/views/animations/transitions)
as a limitation of its transition framework. Its [shared-element guidance](https://developer.android.com/develop/ui/compose/animation/shared-elements/customize)
recommends stable text layout for that context and separately documents remeasurement
at animated bounds. Both platforms provide opacity-based content transitions;
Android's [crossfade guide](https://developer.android.com/develop/ui/views/animations/reveal-or-hide-view)
describes replacing old content with new content.

Relo uses a stable-layout text crossfade during size/spacing transitions. This is
the selected Relo behavior, not a wrapping requirement attributed to either
platform. A synchronous destination measurement at commit supplies the new text
layout; its temporary geometry is restored before publishing a frame. Scroll
offsets and anchor state are preserved, and the pass emits no scroll/page events.
The old and new text layouts fade for the default 150 ms using the shared Rust
sampler and surface frame clock. The destination text stays stable until the
container spring settles. Rapid retargeting captures the currently visible blend,
replaces the prior effect, and continues the container from its current velocity.

Native measurement still follows current allocated width and padding for real
layout and sibling placement. Only the text presentation uses fixed endpoints.
Captures are limited to visible text in changed opted-in subtrees, 64 concurrent
effects, one million pixels per snapshot and four million retained bitmap pixels
per surface. Over-budget text keeps live native layout. Off/reduced motion, reset,
and detach restore live text and release effects. Editable text retains one live
editor and its selection. No document evaluation or endpoint capture occurs on
animation frames; profile commit-time captures and ongoing real layout on devices.

`show=false` normally contributes no layout. With an explicit size exit, it
temporarily contributes only its shrinking animated allocation, while already
being hidden from interaction/accessibility. This is a deliberate opt-in extension
to `show` semantics. Without size exit, `show` leaves flow immediately and can
finish opacity/transform exit as an inert overlay.

### Position for reorder and layout changes

`layout-position` animates a retained node from its old presented layout origin
to its new origin, using a presentation translation after the final layout is
committed. It does not scale contents or interpolate size. Text, borders, and
editors therefore retain their normal geometry. Use `transition-size` separately
when continuous size change is wanted; `layout-none` removes position motion.

This intentionally starts smaller than Motion's full translation-and-scale layout
projection, which can require child scale correction. Motion itself documents
that scale-based layout animation can distort children. [Motion layout tradeoffs](https://motion.dev/docs/react-layout-animations).

Track movement in the nearest layout container's content coordinates. Scrolling,
keyboard viewport offsets, window resizing, rotation, safe-area changes, and
accessibility font-scale changes do not initiate layout-position motion. Existing
transitions must rebase or settle coherently when those coordinate systems change.
Document/state-driven content changes may initiate motion on opted-in nodes.

Position projection, authored transform, and loops have separate internal
channels, composed into one native transform. Compose layout translation outside
the authored transform; do not overwrite a user's `translate-x-*` with reorder
motion. Nested opted-in nodes subtract the ancestor's projected displacement
when computing their own correction, preventing doubled motion. Continuous
height-driven sibling movement is not additionally smoothed every frame by
`layout-position`; project only independent layout commits.

For List, animate only retained visible keyed cells; virtualization does not
cause entry motion. Newly inserted visible items may enter, removed visible items
may exit, and stable visible items may move. Keep native item animators disabled
for the same changes to avoid competing owners. Offscreen updates use final
geometry and do not allocate animation channels. No shared-element IDs, reparent
matching, list-wide staggering, or animated host navigation are introduced.

## 8. Repeating animations

Keep `animate-spin` (one second per rotation) and `animate-pulse` (two-second
cycle). Add `animate-none` to cancel a loop and restore its neutral contribution.
Use one shared pulse specification: ease-in-out from multiplier 1 to 0.5 over
one second, then back to 1 over one second. The exact waveform is a documented
parity correction to today's differing native implementations.
[Tailwind loop reference](https://tailwindcss.com/docs/animation).

Loop contributions compose with resolved style: pulse multiplies current base
opacity; spin adds rotation to the authored rotation channel. Loops must not
write the same native property independently of transitions. One effective loop
selector wins in source order, including `animate-none`; there are no simultaneous
loop recipes on a node. Unchanged class reevaluation never restarts
a loop. Generic `duration-*` affects finite tweens, not built-in loop periods.

Stop loops when hidden/offscreen, backgrounded, detached, reduced-motion, or off.
Resume from their stored phase after temporary visibility/background pauses;
reattachment is a fresh native presentation. Loop curves are sampled in the canonical Rust batch. No script timers are involved.

## 9. Reduced motion, policy, and class resolution

Set a runtime default for new sessions and a live policy on existing sessions, with matching Swift/Kotlin semantics:

```swift
runtime.motionPolicy = .system
session.motionPolicy = .off
```

```kotlin
runtime.motionPolicy = MotionPolicy.System
session.motionPolicy = MotionPolicy.Off
```

Policies are `system`, `reduced`, and `off`; there is no document option to force
motion past a platform preference or a host restriction. `system` follows iOS
Reduce Motion and Android animator-disable settings. A reduced host setting also
applies when the OS permits animation. Android nonzero duration scale adjusts
the motion clock consistently for tweens, springs, and loops; zero means off.
On API 24/25 use the available system setting, not an API 26-only call.

Reduced policy snaps movement, scale, rotation, size, spacing, radius, border width,
shadow strength, layout, and numeric value channels; disables loops/delays; and
snaps opacity and color as well. Accessibility fades are not enabled in this version. Off snaps all channels and releases pending exits immediately. A
policy change affects active motion on the next frame, without resetting state.
System preference changes are observed while attached, not sampled only at mount.

For a subtree, extend the existing Theme with an optional `motion` prop, leaving
its required `tokens` prop unchanged:

```xml
<Theme bind-tokens="{}" motion="off">
  <RcDialog model="dialogOpen" title="Edit profile">
    <Text text="Animation disabled for this subtree." />
  </RcDialog>
</Theme>
```

The narrowest inherited restriction wins; a nested `system` cannot override a
host/ancestor `off`. Forward the same optional prop from RcTheme. This avoids a
new configuration wrapper or an inherited animation stylesheet. Animation classes
on a template invocation still affect its rendered root only; use Theme for all
anatomy parts and descendants.

Support `motion-safe:` and `motion-reduce:` as environmental class variants.
`motion-reduce:` applies under effective reduced/off policy, while hard policy
limits always win. For example:

```xml
<View class="w-8 h-8 bg-surface animate-pulse motion-reduce:animate-none" />
```

Allow at most one environment prefix and one control-state or lifecycle prefix,
in that order, such as `motion-safe:pressed:scale-95`. Control and lifecycle
prefixes cannot combine. Extend strict validation accordingly; do not add CSS
selectors, `data-*` matching, group selectors, arbitrary nested variants, or
state-dependent layout arrangement. Control-state transforms are allowed;
control-state layout utilities remain forbidden.

Resolve recipes and ordinary utilities with the existing precedence, then
environmental eligibility and control states. Lifecycle styles are separate
endpoint overrides, never new enabled/selected/expanded state. Phase-specific
motion configuration takes precedence over base configuration. Policy caps and
`motion-none` are applied last. Unknown syntax and invalid dynamic settings fail during staged preparation. Selectors with no corresponding native presentation property have no visual effect.

## 10. Relo UI Components motion plan

Components use the same public utilities and generic native channels. There is
no separate component animation engine, per-component native registration, or
platform-specific XML. Update source definitions, builder/generator inputs,
registry hashes/version requirements, and shared backend-owned copies through
the existing shared registry generation and sync workflow.

Proposed component recipes:

| Family | Proposed default and required structural work |
| --- | --- |
| Button, Toggle, Toggle Group, Badge | `spring-fast` for colors/opacity and existing shape/border changes; preserve stable roots and meaningful feedback. No bouncy preset by default. |
| Checkbox, Radio | Critical color/opacity/scale springs; retain the indicator. Logical checked state updates immediately. |
| Switch | One persistent track/thumb; critical track color and thumb translation springs. Remove the current alternative `if` branches. |
| Input, Textarea, Select trigger, OTP slot chrome | Critical border color/width and foreground springs; focus/error meaning applies immediately. Native caret/editing remain native. |
| Accordion, Collapsible | Retained height-to-zero exit and intrinsic-height enter; chevron rotates 0↔180 with a spring. Cache natural content measurement. |
| Dialog, Alert Dialog | `spring-fast` for opacity, scale 0.95↔1, and paired backdrop opacity. Retain the reference's restrained endpoints. |
| Sheet, Drawer | Fade plus a small offset toward the configured edge, default spring. Use the pinned Sheet's restrained offset as the reference; large full-panel travel is customizable. Existing detent/drag behavior stays unchanged. |
| Popover, Tooltip, Hover Card, Select/Combobox content, menus | `spring-fast` for opacity, subtle 0.95↔1 scale and spacing-2 directional offset from resolved placement. Preserve existing open/close delays. |
| Tabs | Trigger colors and indicator opacity; retained content visibility. Do not add a sliding shared indicator or force content-enter motion absent in the reference. |
| Progress | `transition-value` for determinate fill with bounded default spring; indeterminate remains native. |
| Toast, Sonner | Fade plus a small vertical spring offset; keyed stack position motion. Notification expiration and announcements use logical lifecycle, not animation completion. |
| Sidebar | Explicit width transition for expanded/icon modes; retained labels fade. Do not remount controls/editors just to animate width. |
| Navigation Menu | Small popup fade/scale and directional content movement where current anatomy supports stable identity; viewport size transition. No shared-element matching. |
| Skeleton, Spinner | Unified pulse/spin, stopped offscreen and under reduced motion; static accessible loading state remains. |
| Other static catalog parts | No gratuitous entrance or idle motion; animate only interactive state changes that have a reference counterpart. |

Recipe details must be recorded per public part in `components/COVERAGE.md` when
implemented, including the pinned source, native adaptation, reversal behavior,
reduced-motion fallback, and visual evidence. This is a catalog-wide audit, not a
promise to animate every decorative part or to copy all web CSS effects.

### Proposed component excerpts

A stable switch thumb uses normal class targets. This excerpt is inside the
existing RcTheme color scope:

```xml
<Component name="RcSwitch" props="value=false, label='', enabled=true">
  <Checkable bind-value="props.value" bind-label="props.label"
             bind-enabled="props.enabled" role="switch"
             class="disabled:opacity-50" on-change="emit change with event">
    <Row bind-class="'w-8 h-5 p-0.5 rounded-full transition-colors ' +
                     (props.value ? 'bg-rc-primary' : 'bg-rc-input')">
      <View bind-class="'w-4 h-4 rounded-full bg-rc-background transition-transform ' +
                        (props.value ? 'translate-x-3' : 'translate-x-0')" />
    </Row>
  </Checkable>
</Component>
```

The production definition retains existing validation props and must choose the
appropriate physical offset under Direction/RTL. The excerpt illustrates stable
identity, not a complete replacement of the checked-in component.

```xml
<Component name="RcCollapsibleContent" props="expanded=false">
  <Column show="props.expanded"
          class="gap-2 pb-2.5 transition-size overflow-hidden enter:h-0 exit:h-0">
    <Slot />
  </Column>
</Component>
```

Inside RcAccordionItem's existing scope, replace the static chevron's class with:

```xml
<RcIconChevronDown
  bind-class="'w-4 h-4 transition-transform ' + (props.expanded ? 'rotate-180' : 'rotate-0')" />
```

Inside RcDialog, put the presence recipe on its Popup root. Consumers can then
override root motion through the existing invocation-class convention:

```xml
<RcDialog model="dialogOpen" title="Edit profile" class="spring-soft spring-response-360">
  <TextField label="Name" model="name" />
</RcDialog>
```

For a node-specific opt-out use `class="motion-none"`. For a component with motion
on multiple internal parts, use the Theme subtree policy. Do not imply that a
root class cascades into internal component descendants.

## 11. Native execution and performance

### Keep the implementation small

Use a parsed immutable motion plan, a small table of typed scalar/vector presentation
channels per active native node, and one frame coordinator per attachment. Vectors
are fixed collections of scalar samples, not another solver or animation graph.
ReloCore owns grammar, bounds, plans, and pure spring/tween sampling math; native
renderers own resolved colors, geometry, the frame clock, and view/layer writes.
No UI objects, frame timers, or native lifetimes enter the platform-free core.

Implement the same small analytical damped-spring equation in the current Swift
and Kotlin cores and check both against shared numeric fixtures:

```text
mass * acceleration + damping * velocity + stiffness * (position - target) = 0

responseSeconds = responseMilliseconds / 1000
naturalFrequency = 2 * pi / responseSeconds
stiffness = mass * naturalFrequency^2
dampingCoefficient = 2 * dampingRatio * sqrt(stiffness * mass)

critical dampingRatio = 1
critical dampingCoefficient = 2 * sqrt(stiffness * mass)
```

Keep full precision when deriving these values. The default coefficient is the
exact critical value, not a rounded approximation such as 45 for stiffness 500.
The inverse response conversion is `2 * pi * sqrt(mass / stiffness)`. With
response plus ratio, mass scales the derived coefficients together, leaving the
normalized trajectory unchanged; mass is mainly useful with raw physical overrides.

For the critical branch, with initial error `e0 = value - target`, velocity `v0`,
and natural frequency `w`, sample directly:

```text
error(t) = (e0 + (v0 + w * e0) * t) * exp(-w * t)
velocity(t) = (v0 - w * (v0 + w * e0) * t) * exp(-w * t)
value(t) = target + error(t)
```

Wave is the behavior/parameter reference, not a byte-for-byte solver dependency.
The pinned implementation uses frame-step numerical integration and adjusts the
derived damping coefficient in its response initializer. Relo instead uses exact
derived critical coefficients and analytical sampling, so responsiveness tuning
cannot accidentally alter the damping ratio or depend on display cadence.
[Wave spring derivation](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Spring.swift),
[Wave stepping](https://github.com/jtrivedi/Wave/blob/27b7e1d2d42b8a4f56d9e84213910b0441c8b810/Sources/Wave/Internal/SpringInterpolatable.swift).

Sample from monotonic elapsed time, with no fixed 60 Hz assumption or accumulated
Euler integration drift. Handle under-, critical-, and overdamping. Retargeting
changes the target and initial conditions at the current sample time. A maximum
five-second spring safety lifetime prevents pathological configs from retaining
an exit forever; at expiry settle exactly and report an opt-in diagnostic.
This cap resets on a genuinely changed target, not an unrelated render.

Stop when both position error and speed are below property-specific thresholds.
Proposed error/speed thresholds are 0.1 logical unit / 1 unit per second for
translation/size/spacing/radius/border width; 0.001 / 0.01 per second for scale,
opacity, color components, shadow strength, or normalized control values; and
0.1 degree / 1 degree per second for rotation. Terminal values are exact targets.
Apply constraints to constrained channels: no negative size/spacing/radius/border
width/scale, or out-of-range opacity, shadow strength, color components, and fills.
On a bound collision discard only outward velocity. Decorative translation and
rotation may overshoot. Do not quantize the spring state to pixels each frame.

### Color and constrained-property continuity

Resolve native dynamic colors in the attached trait/theme environment, convert
them to a shared premultiplied linear-sRGB RGBA vector, and spring each component
with its own retained velocity. Never animate hex strings or a restarted common
progress value. Premultiplication makes transitions to/from transparent colors
avoid an unwanted black fringe. Use the same conversion fixtures on both platforms.

At the native boundary enforce alpha 0..1 and premultiplied RGB 0..alpha. Project
the presented vector and outward velocity into that valid range when necessary;
retain valid/tangential velocity components. Retarget from this constrained
presentation state, not from an invisible out-of-gamut value. Opacity and other
bounded scalar channels use the analogous bound rule. Boundary collisions are
the deliberate exception to unconstrained velocity preservation; default critical
steps from rest do not overshoot, but reversed momentum and bouncy opt-ins can.

Radius is bounded by current presented dimensions; a capsule resolves its numeric
target from current bounds and retargets during size changes. Do not start a new
radius animation on every unchanged frame. Semantic/accessibility state and
touch-target constraints remain current even while chrome is moving.

### Platform responsibilities

| Layer | Work |
| --- | --- |
| Android `relo-core` | Pure plan parsing, validation, sampling, fixtures |
| Android `relo-views` | Choreographer-driven coordinator; native alpha/transform/color writes; affected-container sizing; recycling and Popup integration |
| Android `relo-compose`, `relo-ui` | Hosting/convenience and policy plumbing only |
| iOS `ReloCore` | UIKit-free equivalent plans/sampling and fixtures |
| iOS `ReloUIKit` | CADisplayLink-driven coordinator; UIView/CALayer channels, measurements, containment, recycling and Popup integration |
| iOS `ReloSwiftUI`, `ReloUI` | Hosting/convenience and policy plumbing only |

Android's SpringAnimation supports changing a running destination, but using it
only on Android would create two solvers and threshold models. Recommend the
small common mathematical contract with native frame drivers first; native
driver substitutions require parity and velocity evidence, not a new public API.
[Android spring retargeting](https://developer.android.com/develop/ui/views/animations/spring-animation).

Use compositor-backed alpha/transform properties. Disable unintended implicit
Core Animation actions when writing explicit frame values. Color/radius/border
springs may require native redraw; mutate cached drawables/layers rather than
allocating them per frame. Keep shadow paths cached until geometry changes; map
shadow strength through existing native recipes. Trait changes re-resolve dynamic colors and
apply them immediately, rather than animating a stale trait/theme representation.
Font metrics, arbitrary blur/filter pipelines, and SVG path morphing stay outside
the supported channels. Core supplies float visual border/spacing values; defer
native pixel rounding to layout/drawing boundaries rather than the spring state.

Frame callbacks sample only active channels and apply only changed presentation
values. They do not parse classes, expand templates, evaluate expressions, run
scripts, decode props, reconcile graphs, or write application state. Native
control-state changes use precompiled style/motion buckets. Size/spacing transitions run
only bounded affected layout with cached measurements, not a full document render.

The coordinator stops scheduling frames when idle. Loops may use native layer
animation when they preserve composition and pause/policy behavior; that is an
internal optimization, not required for the initial engine. Do not introduce a
general animation graph or a second native animator that competes for a channel.
Respect platform frame cadence/power policy; requesting a refresh rate does not
guarantee it. [Apple display-link timing](https://developer.apple.com/documentation/quartzcore/cadisplaylink/preferredframeraterange).

### Lifetime and bounds

Animation records are attachment-owned and include a generation token. Detach,
close, reset, successful source replacement, cell recycling, and native target
disposal cancel relevant channels and release inert exits. Close never waits for
animation completion. Detached data updates reconcile logical state without a
frame clock; reattach renders final current values without replaying enter.

When backgrounded, pause loops and settle finite animations to their latest
target, finishing pending exits. On foregrounding, display final state and resume
eligible loops; do not simulate a large catch-up interval. Ancestor visibility
suppresses descendant motion. Release image loads, delegates, refs, input focus,
native timers, and adapter callbacks at logical removal, even if a view is retained
for visual exit. Existing custom native adapters receive no automatic arbitrary
prop interpolation; renderer-owned boundary transforms are the supported surface.
If an adapter cannot safely preserve an inert visual after disposal, removal is
immediate, with an opt-in diagnostic rather than an unbounded snapshot mechanism.

Proposed attachment defaults: 1,024 active scalar components, 64 looping nodes, and
32 exiting subtrees. Count retained views/resources against existing session
limits; each RGBA spring costs four scalar components. This bound includes the
broader appearance channels and is a starting benchmark limit, not a configuration
requirement for authors. A document cannot increase these limits. Under budget pressure, apply
final values and remove exits rather than delaying state updates or dropping
content; expose a development diagnostic. Coalesce changes in one validated
render batch before scheduling motion. No timer per property and no unbounded
completion queue.

Performance acceptance targets, to validate on representative physical devices:

- Transform/opacity-only frames cause zero document reconciliations and zero
  text/subtree measurements; no sustained per-channel allocation after warm-up.
- At 60 Hz, the added motion sample/write cost targets p95 below 1 ms for a
  40-node scene. At 120 Hz, it should remain below 1 ms on supporting hardware.
- A cached 30-row accordion scene targets p95 below 2 ms for added motion/layout
  work, with no repeated natural-height measurement on unchanged width/content.
- Mixed color/radius/border/shadow/spacing scenes must meet the native frame-deadline
  gate below as well. Record redraws, layout invalidations, shadow-path rebuilds,
  and RGBA channel counts separately; scalar math alone is not the paint/layout cost.
- Mixed scrolling, repeated retargeting, and popup reversal target fewer than 1%
  missed frame deadlines over a defined 30-second run, with device/refresh/power
  state and baseline recorded. Measure native frame traces, not inferred FPS.
- Returning to idle has no motion frame callbacks; repeated open/close/recycle
  returns active records and retained exits to baseline without memory growth.

These are engineering targets, not measured performance claims. Profile release
builds with Android frame tracing/Perfetto and Apple Instruments; test both a
midrange 60 Hz device and an available high-refresh device. Do not claim physical
device performance from simulator/emulator results alone.

## 12. Compatibility and rollout sequence

Keep format 1 and the source+data envelope. New utility vocabulary, conditional
expressions, and optional Theme policy are additive SDK capabilities; older clients reject them as they do
other unknown classes/props. Publish minimum SDK versions in component registry
metadata and target known installed releases. Do not make old clients silently
ignore animation classes or silently change the meaning of an old transition.

Ordinary existing documents retain immediate updates unless they already use
spin/pulse. The unified pulse curve and last-selector-wins loop behavior correct
existing platform differences and need explicit release notes/parity fixtures. Updated component
copies gain animations through a versioned, reviewed copy update; do not rewrite
application-owned copies automatically. Host-supplied native component animations
remain their adapter's responsibility, outside this generic contract.

Rollout sequence (the final release-device and visual matrix gates remain open):

1. Amend the normative technical design; add shared grammar, precedence, lifecycle,
   and numeric motion fixtures, including exact critical damping and vector color
   continuity. Keep existing Android behavior the baseline except
   for explicitly approved extensions/corrections in this document.
2. Prove a vertical slice on both renderers: changing transform target, spring
   reversal, spring opacity/RGBA/radius/border changes, response tuning that stays
   critical, policy changes, and detach cleanup. Use one stable
   switch as the component example.
3. Add retained show/Popup enter-exit, real accordion size/spacing transitions,
   bounded shadow-strength transitions, inert
   removal exits, and visible keyed position movement. Verify native editing,
   focus, containment, clipping, and recycling before wider component updates.
4. Audit all component families and update shared definitions and registry tooling.
   Produce Android/iOS visual captures against the pinned web motion reference;
   record intended differences rather than claiming pixel equality.
5. Complete release-device performance, accessibility, lifecycle, and parity gates;
   document vocabulary, defaults, component overrides, and compatibility.

Use `scripts/android` and `scripts/ios` for platform work. Preserve minSdk 24,
compileSdk 36, JDK 17, JVM target 11, and iOS 16. Keep generated bundles, traces,
captures, and build outputs under ignored build directories or `artifacts/`.
The implementation adds `relo-motion` for C/JNI integration. Motion grammar and math remain in shared Rust; there is no new SwiftUI or Compose renderer.

## 13. Required validation when implemented

| Area | Evidence |
| --- | --- |
| Grammar / precedence | Unknown and inapplicable utilities; numeric bounds; conflicts; invocation overrides; lifecycle/environment variants; conditional precedence/boolean checks/short circuit; dynamic validation failure preserves old motion |
| Springs | Exact critical coefficient and response↔stiffness conversion; shared x/velocity samples for three damping regimes; zero-error/nonzero-velocity cases; rapid reversal and multiple retargets; parameter updates; variable frame intervals; exact rest and safety cap |
| Appearance physics | Opacity/RGBA/radius/border/shadow springs; vector velocity preservation across color retargets; transparent endpoints; gamut/boundary projection; capsule radius during size motion; reuse native paint objects; measure native color/object allocation |
| Prop consistency | Logical values/accessibility update at commit; no synthetic user events; identical targets do not restart; multiple writes coalesce; failed batches preserve last valid trajectory |
| Presence | Show reversal preserves state; if removal destroys state/tasks immediately; remove/reinsert seeds visuals without reviving state; nested exits have one retained subtree |
| Layout / size | Intrinsic height, padding-to-zero, explicit padding/gap springs, content changes mid-expansion, width changes, scroll anchors, RTL, nested position corrections, no accidental scroll/keyboard/resize projection |
| Native lifecycle | Close/detach/background during every phase; successful reset/replace cleanup; failed replacement preserves prior trajectory; stale completion cannot affect a reopened popup |
| Virtualization | Only visible eligible cells animate; reuse clears old state; offscreen mount is not enter; item removal never leaks a visual or handler |
| Editing / accessibility | IME marked text survives neighboring motion; disappearing content ends focus immediately; popup return focus once; VoiceOver/TalkBack values remain current; touch targets and hit testing correct |
| Reduced motion | Live OS and host policy changes, API 24 fallback, nonzero Android scale, full off, appearance snapping, loops disabled, nested policy cannot relax restrictions |
| Component quality | Opening, closing, and repeated reversal captures for each motion family; light/dark, large text, RTL, different widths; pinned reference and deliberate native differences |
| Performance | Native frame traces, active-channel counts, allocation/measurement counters, idle callback count, sustained scrolling/retargeting, teardown memory baseline |

## 14. Implementation and verification

Rust is canonical for utility parsing, phase/state/environment resolution, spring
presets and physical conversion, analytical sampling, velocity-preserving
retargeting, premultiplied linear color projection, tween curves, and spin/pulse.
`relo-motion` exposes a narrow C/JNI ABI. Native adapters supply measurements,
colors, layout and painting; they do not integrate springs or duplicate presets.
The native document/layout runtime remains in place during the broader Rust
migration. Motion is not based on its legacy animation implementations.

The frame loop reuses a fixed 1,024-channel native-owned buffer and performs one
Rust batch. Idle attachments have no frame callback. Loops pause outside native scroll viewports and resume at their saved phase.
Loops are capped at 64 and removal ghosts at 32 (Android also caps captured bitmaps at 16 MiB). Overflow
falls back to immediate presentation. Colors and layout writes are cached; real
height expansion reuses measured child content. Width/content changes can require
new measurement. Paint updates do not publish graphs or evaluate expressions. Removal ghosts are immutable visual captures: opacity/transform exits are preserved; recoloring descendants of a removed capture is outside this implementation.
`translate-inline-N` is the logical X translation used by the RTL switch thumb;
physical `translate-x-N` retains its physical meaning.

Runtime defaults are captured by new sessions; live session policy is `session.motionPolicy`, with `system`, `reduced`, and `off`
enum values. Both reduced and off snap all channels in this version. Theme
restrictions remain inherited, and live OS preferences are observed. Successful
reset/replace clears presentation history; failed preparation leaves it intact.
Reattachment presents current targets without replaying entry animations.

Generated component recipes are registry version 0.2.0, requiring core 0.3.0
and native component support 0.2.0. These are compatibility requirements for the
next release, not a claim that SDK artifacts have been published. Existing
backend-owned gallery copies are updated by the existing sync tool.

Validation includes the Rust shared fixture/solver suite, native core suites,
all component exports, Android emulator motion integration, and UIKit simulator
motion integration. Tests cover stable node identity, reversal, continuous panel
layout, popup reopening, reset/reattachment, keyed movement, failed preparation,
and allocation-free Rust batches. Release solver benchmark results and remaining
performance gates are recorded in `fixtures/motion/VERIFICATION.md`.

Physical-device 60/120 Hz traces, thermal/stress runs, and the complete per-family
visual/accessibility matrix remain release gates. Simulator/emulator correctness
and host solver timings do not establish end-to-end device frame pacing.
