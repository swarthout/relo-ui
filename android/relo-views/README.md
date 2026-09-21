# Native styling and flex layout

Relo renders actual Android Views. Documents compose small primitives and reusable XML
components; they do not carry CSS or depend on a browser. The examples in
`backend/app/ui` demonstrate the default visual system.

## Theme

`RemoteView.theme = RemoteTheme(...)` overrides native semantic color, font-size and
radius dictionaries. Unspecified values use light/dark defaults from the attachment's
configuration. Theme changes update existing Views without replacing editors or sessions.
Use Android configuration recreation for system appearance, density, font scale and RTL
changes, as in the examples app.

```kotlin
remoteView.theme = RemoteTheme(
    colors = mapOf(
        "accent" to 0xff146c52.toInt(),
        "on-accent" to 0xffffffff.toInt(),
    ),
    radii = mapOf("card" to 12f, "control" to 8f),
)
```

The default palette uses neutral surfaces, emerald actions, subtle borders and paired
foreground roles. This follows the semantic-token approach illustrated by
[shadcn's theming guide](https://ui.shadcn.com/docs/theming), adapted to native controls.
It is not a shadcn or Tailwind runtime.

- Surface roles: `background`, `card`/`surface`, `muted`, `surface-disabled`.
- Foregrounds: `foreground`/`primary`, `muted-foreground`/`secondary`,
  `card-foreground`, `disabled`, `on-accent`, `on-danger`.
- Emphasis: `accent`, `danger`/`destructive`, `border`/`separator`, `input`, `ring`.
- Legacy `primary` and `secondary` retain their existing **text-color** meanings;
  use `accent` + `on-accent` for the filled action. This is intentionally different
  from shadcn's primary/secondary surface names. Override the exact tokens you use;
  aliases have equivalent defaults, not linked custom overrides.
- Typography: `font-large-title/title/headline/body/callout/caption/button` uses sp;
  `font-normal/medium/semibold/bold` overrides weight in source order. Medium and
  semibold currently use Android's bold face, not variable-font interpolation.
- Shape: `rounded-none/sm/md/lg/xl/2xl/card/control/full`, `border`, `border-0/2`,
  `border-{color}`, `shadow-sm/none`.
- Text alignment: `text-left/center/right`; other `text-*` values are color tokens.
- Controls: `button-prominent/bordered/plain`, `input-outlined/filled`, `toggle-default`.
  Buttons have 48dp minimum touch dimensions. Explicit author sizing must leave enough
  room for the control and scaled text. Inputs retain native IME, selection and autofill.
- `focused:`, `pressed:`, `invalid:`, `disabled:` appearance overrides follow that
  increasing priority; they refresh with actual drawable state. Geometry variants are
  rejected. Removing a class resets its former background, padding, shape and elevation.

## Supported flex subset

`Row` and `Column` use one small flex engine. The algorithm and utility parser live in
`relo-core/layout`, with no Android dependencies. `views/layout/FlexViewGroup` handles
native intrinsic measurement, remeasurement and final placement.

| Utilities | Behavior |
| --- | --- |
| `flex-row`, `flex-col`, either with `-reverse` | Override the container's default axis/direction |
| `flex-nowrap`, `flex-wrap`, `flex-wrap-reverse` | Pack lines using hypothetical item sizes and gaps |
| `flex-1` | Zero basis, grow 1, shrink 1 on a bounded main axis |
| `flex-auto`, `flex-initial`, `flex-none` | Auto basis with grow/shrink 1/1, 0/1, 0/0 |
| `grow`, `grow-0`, `shrink`, `shrink-0` | Individual flex factors |
| `basis-{length}` | Initial main-axis size; auto uses measured content/explicit size |
| `items-start/center/end/stretch` | Cross-axis alignment (default stretch) |
| `self-auto/start/center/end/stretch` | Item alignment override |
| `justify-start/center/end/between/around/evenly` | Remaining main-axis space per line |
| `content-start/center/end/between/around/evenly/stretch` | Wrapped line distribution; default stretch |
| `gap-*`, `gap-x-*`, `gap-y-*` | Physical horizontal/vertical gaps; hidden items add no gap |
| `w-*`, `h-*`, `min-w-*`, `min-h-*`, `max-w-*`, `max-h-*` | Flex item dimensions and constraints |
| `fill` | Request bounded width and height; retained for existing documents |

Lengths are spacing indices from 0 through 999, optionally ending in `.5` (4dp per
unit), `full`, `1/2`, `1/3`, `2/3`, `1/4`, `3/4`, or `auto`. `max-*` also accepts `none`.
For example `w-20` is 80dp, `basis-1/2` is half the bounded inner main dimension.
Padding uses the same numeric scale with `p/px/py/pt/pb/pl/pr/ps/pe`. Shorthands expand
in source order. There are no negative lengths or arbitrary CSS expressions.

Dimension/constraint utilities describe **items of Row/Column**. Use a Row/Column
wrapper when sizing content inside an Overlay or Scroll. Overlay retains its existing
frame behavior; these utilities are not a general constraint solver for every Android
parent. Margins, auto margins, `order`, baseline alignment, grid, absolute positioning,
responsive selectors and CSS min-content/max-content sizing are outside this subset.
Use gap and padded wrappers for separation. Unsupported utility names fail validation.

### Sizing rules and deliberate browser differences

1. Measure intrinsic content with the available cross-axis width. Stretch that width
   before measuring nested columns/rows so labels do not measure at an artificial zero width.
2. Pack visible items using basis clamped to min/max. Subtract gaps from line space.
3. Distribute growth proportionally; distribute shrink by shrink × original basis.
   Freeze items hitting min/max and redistribute remaining space. Explicit minimums
   win over maximums; impossible minimums or `shrink-0` can intentionally overflow.
4. Remeasure at the resolved main size before computing line cross size. This is
   essential for multiline native text. Apply alignment and perform final exact measures.
5. Mirror coordinates for RTL/reverse without reordering native children or identity.
   Round physical edges only at the Android boundary.

The implicit minimum main size is **zero**, not CSS's automatic min-content minimum.
For a nonshrinking action use `shrink-0`; for an explicit minimum use `min-w-*` or
`min-h-*`. Distribution starts from clamped bases, a deliberate simplification of the
browser freeze algorithm. The engine does not reproduce every CSS intrinsic-size edge case.

Unbounded scroll axes keep content size: they do not grow `flex-1` or resolve percentage
bases. Percentages on an unbounded axis fall back to intrinsic size. Scrolling content
must have an actual bounded viewport. A column's children stretch horizontally by
default; a row's children stretch to its line height unless they have an explicit cross
size or `self-*`. Overflow does not silently reduce font sizes or truncate labels.

```xml
<Column class="p-5 gap-4 bg-background">
  <Row class="items-center gap-3 justify-between">
    <Column class="flex-1 gap-1">
      <Text text="Your next trip" class="font-title" />
      <Text text="A few places worth slowing down for."
            class="font-callout text-muted-foreground" />
    </Column>
    <Button title="Search" class="button-prominent shrink-0" />
  </Row>
  <Row class="flex-wrap gap-2">
    <Text text="Near the water" class="px-3 py-2 rounded-full bg-muted" />
    <Text text="Breakfast included" class="px-3 py-2 rounded-full bg-muted" />
  </Row>
</Column>
```

## Images

The built-in Image primitive includes default loading, stable placeholder sizing and
attachment-owned cancellation. See [the image guide](IMAGES.md) for host integrations,
cache/network limits and lifecycle guarantees.

## Validation

Run `scripts/android test` for deterministic geometry, constraints, line distribution,
reverse axes, utility parsing, invalid syntax and randomized space-conservation tests.
Run `scripts/android examples-test` for actual Android text remeasurement, RTL, wrapping,
GONE children, scroll sizing, theme/state updates and existing example/lifecycle tests.
`examples-screenshots` captures verified real UI states for visual review.
