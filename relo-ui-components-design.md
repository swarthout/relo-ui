# Relo UI Components: design proposal

Status: approved for implementation on 8 October 2026; implementation progress is tracked in `components/COVERAGE.md`.
Date: 8 October 2026.
Product: **Relo UI Components**, a separate package importing ReloUI.

The proposed library implements the shadcn/ui component catalog as editable,
server-owned XML wherever practical. Applications install one native support
package per platform and copy only the definitions they want using a CLI. New
compositions and visual changes then ship through their existing Relo documents.
General-purpose primitives belong in ReloUI; component definitions, default
recipes, registry tooling, and unavoidable component-specific support belong in
Relo UI Components.

This document records the approved architecture and acceptance criteria. API
illustrations describe intended contracts; `components/README.md` and its coverage
ledger distinguish shipped behavior from remaining implementation work.

## 1. Confirmed scope

The following choices reflect the user's clarification and subsequent approval:

| Decision | Confirmed direction |
| --- | --- |
| Platforms | iOS UIKit first, then Android Views; existing Android behavior/tests remain the baseline for existing contracts |
| Catalog | All documented components except Chart, Data Table, Native Select, Menubar, Kbd, Hover Card, and Tooltip; additional web-specific exclusions may be justified in the ledger; retain Form and Sonner compatibility recipes |
| Blocks | Excluded for now |
| Visual reference | Current default shadcn appearance with neutral colors |
| Backend artifacts | Portable XML, theme/recipe files, icons, and metadata; provide the first integration example for the existing shared Python backend |
| Setup | One native dependency and one registration call per platform; subsequent components need no application-specific native implementation |
| Icons | Lucide; copy individual icon XML definitions using a command; generic secure path rendering in ReloUI |

The current [component catalog](https://ui.shadcn.com/docs/components) includes
newer entries such as Attachment, Bubble, Marker, Message, Message Scroller, and
Questionnaire. The catalog contains 64 entries; the seven explicit exclusions
leave 57 target entries before any additional justified web-only exclusions.
Table remains in scope: it is distinct from the excluded Data Table.
Menubar, Kbd, Hover Card, and Tooltip are deferred at the user's request, even
where native equivalents could be useful. Record any additional exclusions with
reasons in the coverage ledger for review.
The current [Button documentation](https://ui.shadcn.com/docs/components/button)
offers multiple underlying web implementations; “base style” here means the
chosen appearance, not a requirement to reproduce a particular React library.

Freeze an approved upstream source commit, preset, component/part inventory,
documented variants, and reference screenshots in the registry release. The
upstream main commit observed during research was
[`0132174664c07d41262fb51012d0cc782e458e6c`](https://github.com/shadcn-ui/ui/commit/0132174664c07d41262fb51012d0cc782e458e6c).
This is a research snapshot, not yet the approved reference. Future upstream
additions enter a new release rather than silently extending this project's
completion target.

“All” means each approved component and its exported parts, documented variants,
important interactions, and accessibility semantics. It does not mean supporting
arbitrary React callbacks, CSS selectors, or
executing web dependencies. Each web-only behavior gets an explicit native
equivalent in the coverage ledger. No component is considered complete with only
a static visual placeholder.

## 2. What the repository supports today

The starting contract is [native-ui-technical-design.md](native-ui-technical-design.md).
Implemented Android contracts and tests are authoritative when the design is
broader than the implementation. Relevant code is in
`android/relo-core/.../Contracts.kt`, `Validation.kt`, and `RuntimeTest.kt`, with
UIKit equivalents in `ios/Sources/ReloCore` and `ios/Sources/ReloUIKit`.

| Existing capability | Consequence for this library |
| --- | --- |
| Standalone `Component` definitions; one rendered root | Each copied XML file can export one reusable part |
| Default/named slots; caller-owned fill scope | Cards, fields, input groups, and composed content already have an authoring foundation |
| `value` + `change {value}` + `model` | Reuse the existing controlled-state convention for selections, expanded state, and editable inputs |
| Local state, `show`, `if`, keyed `For`, virtualized `List` | Ordinary composition and small presentation interactions stay in XML |
| Pure bindings and bounded sequential scripts | No JavaScript runtime or downloaded native code is needed |
| Root class forwarding and semantic classes | Application overrides can remain predictable and local |
| `Pressable`, `Icon`, paged horizontal `Scroll` | Composed buttons and carousels have useful existing primitives |
| Complete `{source, data}` responses | The client continues receiving self-contained documents |

Important limits found in implementation:

- Custom native registrations are **leaves**; they cannot currently host XML
  children. A native “dialog adapter” cannot simply receive a `Slot` today.
- `Overlay` paints coincident children in its own bounds. It is not a modal,
  anchored popup, focus trap, or presentation portal.
- `Toggle` is a platform switch. It is not shadcn's pressed button. `Progress` is
  indeterminate activity, not a determinate progress bar.
- Current control-state class validation covers Button, TextField, TextArea, and
  Toggle, not Pressable. Generic roles, selected/expanded semantics, group keyboard
  navigation, and accessibility relationships need explicit work.
- Inputs currently combine an editor with a visible label. Separate Field/Label
  composition needs an accessible editor-only mode and relationships.
- Theme token dictionaries exist, but colors are restricted to a fixed vocabulary.
  Relo's `primary`/`secondary` mean foreground colors and `accent` means brand
  emphasis. They must not be reinterpreted as shadcn surface tokens.
- Expressions have no calls, filtering, string methods, or date math.
- Layout sizing utilities primarily describe items inside Row/Column. General
  aspect-ratio measurement, popup sizing, grid tracks, and clipping are absent.
- The icon vocabulary is small and maps to platform symbols. That alone cannot
  match a consistent shadcn icon set.

These limits must be solved in their actual owners, not hidden inside templates
that appear valid but depend on nonexistent APIs.

## 3. Distribution and dependency boundaries

Develop the package in this monorepo for shared fixtures and coordinated changes,
but publish it independently. This does not require moving the shared backend or
duplicating templates by platform.

```text
ReloUI (existing product)
  platform-free contracts, parser, state, reconciliation, styles
  Android View renderer / UIKit renderer
  generic presentation, input, layout, accessibility, gesture primitives
                         ↑ imports
Relo UI Components (separate distribution)
  registry + CLI + editable XML + default theme/recipes + icon assets
  one Android native library / one Swift package product
  small, bounded component-specific engines when needed
                         ↑ applications depend on and register once
Application
  copies selected server definitions and edits them
  assembles complete source + data documents
  owns business actions, routing, validation policy, and persistence
```

Proposed development layout:

```text
components/
  README.md
  registry/                     release metadata and per-item file/dependency lists
  xml/<component>/              editable one-Component-per-file definitions
  themes/                       editable light/dark tokens and finite recipes
  xml/icons/                    copied Lucide XML definitions and license notices
  cli/                          component-copy/build/check commands
  android/                      single relo-ui-components artifact
  Package.swift                 ReloUIComponents product, imports ../ios
  ios/                          native support sources and tests
  fixtures/                     shared data, interactions, and expected projections
```

Package coordinates are proposed: `com.relo_ui:relo-ui-components` and Swift
product `ReloUIComponents`. Android support imports `relo-views` and `relo-core`;
Apple support imports `ReloUIKit` and `ReloCore`. Avoid dependencies on convenience
modules when the underlying renderer API suffices. Compose and SwiftUI continue
hosting those renderers; no additional renderer or custom SwiftUI registration.

One public support artifact per platform includes all component-specific support,
even if internal source files are split. There is no calendar native package,
OTP native package, or per-component application registration. General native
primitives still ship through ReloUI's existing renderer modules.

Illustrative setup, **proposed APIs**:

```kotlin
val runtime = ViewRuntime()
ReloUIComponents.install(runtime)
```

```swift
let runtime = UIKitRuntime()
ReloUIComponents.install(into: runtime)
```

Installation registers support actions, specialized adapters, and bundled asset
resolvers once. Theme changes are XML/data driven after setup. A host can override
theme/asset resolution through one standard integration point.

### What belongs where

| Responsibility | Owner | Reason |
| --- | --- | --- |
| Popup placement, focus restoration, safe area, keyboard avoidance | ReloUI | Useful to any server-defined UI |
| Checkable/adjustable semantics, native editing, gesture recognition | ReloUI | Platform mechanics must be reusable and accessible |
| Generic layout, selected-state styling, theme scopes, vector assets | ReloUI | Required beyond this catalog |
| Dialog anatomy, button variants, menu rows, calendar cells | Components XML | Editable appearance and composition |
| Neutral palette, radius scale, component recipes | Components assets/XML | Product appearance, not core defaults |
| Calendar projection and query transforms | Components support package | Catalog-specific bounded data algorithms; no app code required |
| Authentication, network searches, file picking/uploading, app links | Host's existing services | Component appearance does not own business capabilities |

Use native code when it supplies essential mechanics or a bounded algorithm;
keep component anatomy and visual parameters in editable files. Minimize total
specialized native code, not merely the count of files under `components/`.
Promoting a large component implementation to core just to make this package
look small would defeat the architectural goal.

## 4. Proposed ReloUI additions

These are independently useful core features. Names and full contracts must be
reviewed and incorporated into the technical design before implementation.

| Addition | Proposed contract | Components unlocked |
| --- | --- | --- |
| `Theme` | One child; scoped JSON tokens and finite named recipes, inherited through presentation; transparent layout and root-class forwarding | All |
| Semantic Pressable/selection | Roles, selected/expanded/mixed state, disabled behavior, focus/pressed/selected utilities; dedicated checkable and selectable semantics where roles alone are insufficient | Button, Checkbox, Radio, Toggle, Accordion, Tabs |
| `SelectionGroup` | Child-hosting semantics and focus coordinator; controlled `value`, single/multiple mode, orientation; scoped item identity and arrow/home/end behavior | Radio Group, Toggle Group, Tabs, menus |
| `Popup` | One content child; controlled boolean `value`; modal/anchored/edge modes; instance-local anchor ref; emits `change {value}` and dismissal reason | Dialog, Popover, Sheet, Drawer, menus |
| Native child-hosting contract | SDK owns reconciliation and logical children; explicitly registered containers receive managed child hosts; leaf is the unchanged default | Popup and generic gesture/layout containers |
| Gesture wrapper | One child; bounded long-press and drag intent; cancellation/scroll arbitration, accessible alternatives | Context Menu, Drawer, Resizable |
| Layout additions | Aspect ratio, fixed/weighted grid tracks, directional clipping, independently rounded edges, bounded popup constraints | Calendar, Table, Avatar, Button Group, Input Group |
| Editor extensions | Placeholder, editor-only presentation, explicit label/description/error associations; styleable chrome without replacing IME behavior | Input, Textarea, Field, Input Group |
| Range and progress primitives | Controlled single/multiple numeric values, bounds/step, accessible increment/decrement; determinate progress value/max | Slider, Progress |
| Scroll/List extensions | Settled offset/live-edge signals, preserve keyed reading anchor on prepend/resize, opt-in follow-end, scroll-to-item/end, scrollbar styling | Message Scroller, Scroll Area, Carousel |
| Path-based Icon and motion | Validated server-defined geometry, theme tint; bounded transitions/shimmer/spin recipes with reduced-motion behavior | Lucide icons, Spinner, Skeleton |
| Rich text | Validated runs/links/code spans with selection and accessible link actions; optional bounded structured blocks | Typography, Message content |
| Accessibility relationships | Scoped label/description/control links, heading/table/dialog/live-region semantics and announcements | Field, Alert, Table, overlays, Toast |

Do not add an unrestricted canvas, CSS engine, dynamic action calls, script timers,
arbitrary eval, or a second layout/rendering runtime to achieve coverage. Additions
extend the vocabulary while preserving fixed format-1 meaning. Older installed
clients reject unknown primitives as today; a format number is not a guarantee
of vocabulary availability.

### Presentation and native children need a precise lifecycle

Popup remains in the same logical session, with the same keys, state, event
boundary, refs, and caller/callee slot scopes. Only its native presentation moves.
The SDK creates and reconciles its content; adapters cannot independently expand
XML, mutate logical children, or start a second session.

For a controlled open state, show changes do not synthesize user events. Escape,
Android Back, outside press, explicit close, and allowed swipe dismissal each
produce one close request. Modal content constrains accessibility focus, restores
focus to a surviving trigger, and makes background content inaccessible. Nested
presentations form a bounded stack owned by the attachment. Anchor disappearance,
surface detach/close, failed replacement, keyboard changes, and controller
containment have explicit cleanup rules. Detach releases windows/controllers;
reattach restores presentation from logical state. Alert Dialog disallows outside
dismissal by default and emphasizes an explicit cancel path.

An anchored popup uses an instance-local ref and safe-area collision handling,
not a global DOM-like selector. Existing `present`/`dismiss` scripts continue to
mean **host navigation**; local component overlays use Popup state. This avoids
requiring app-defined routes for every dialog.

### Composition without implicit child context

Default API: controlled roots and explicit props/events. For example, an
application owns `activeTab`, passes it to `RcTabs`, and binds each part's explicit
selected state. Named slots carry arbitrary content. Do not copy Radix's implicit
React context or `asChild` semantics into XML by accident.

SelectionGroup provides only semantic item membership/focus; it does not expose
arbitrary private state to descendants. Template events still forward explicitly.
If later ergonomic compound APIs need context, propose it separately with scope,
identity, and validation rules. The initial catalog must remain usable through
controlled props without such a dependency.

Scoped slots are deferred. Excluding Data Table and Chart removes the strongest
initial need for caller-authored item contexts. Calendar can accept explicit day
styles and controlled selection while its own XML definition renders keyed cells.
Ordinary default/named slots remain sufficient for this release. Revisit a narrow
immutable slot-context API only if an included component proves it necessary.

## 5. Styling and visual fidelity

Follow shadcn's [semantic theming approach](https://ui.shadcn.com/docs/theming),
with an editable light/dark theme and per-part classes. Use a separate vocabulary
such as `rc-primary`, `rc-secondary`, `rc-accent`, and `rc-popover` rather than
changing the meaning of existing Relo tokens. Include foreground partners
and sidebar tokens, typography roles, border/ring opacity, spacing, radii, and
motion settings. No CSS is delivered to native clients.

Proposed generic Theme dictionaries define tokens and typed recipes. Recipe
entries are finite style property maps with supported state buckets, not selectors
or arbitrary code. `RcTheme.xml` wraps the generic Theme with package defaults;
applications copy and edit it. A manifest includes derived token values rather
than requiring native runtime OKLCH/CSS calculations. Release tooling converts
the pinned upstream palette to platform-ready sRGB values, preserving alpha and
checking gamut/contrast. Typography and interaction state remain trait aware.

Example theme fragment, **proposed artifact format**:

```json
{
  "colors": {
    "rc-primary": {"light": "#171717", "dark": "#FAFAFA"},
    "rc-primary-foreground": {"light": "#FAFAFA", "dark": "#171717"},
    "rc-muted": {"light": "#F5F5F5", "dark": "#262626"}
  },
  "radii": {"rc-control": 6, "rc-card": 12},
  "recipes": {
    "rc-button-default": {
      "base": {"background": "rc-primary", "foreground": "rc-primary-foreground"},
      "pressed": {"backgroundOpacity": 0.9},
      "disabled": {"opacity": 0.5}
    }
  }
}
```

Those values illustrate the confirmed neutral direction. Release tooling reads
the exact current-default palette, preset and geometry from the pinned reference
before implementation; this fragment is not a complete theme.

Style customization works at four levels:

1. Change scoped theme tokens to rebrand all copied components.
2. Use documented `variant`/`size` props to select editable recipes.
3. Apply invocation `class` to override the component's rendered root, preserving
   the existing definition-first/invocation-last order.
4. Change copied XML or documented part classes (`contentClasses`,
   `triggerClasses`, `labelClasses`) to customize internal parts.

Invocation classes do not secretly style descendants. A Popup-root override does
not automatically reach its content panel; its wrapper exposes `contentClasses`.
State recipes must use actual native state, including selected/expanded/hovered
where supported. Preserve existing disabled > invalid > focused > pressed
priority and define selection as a base state with explicit overlapping rules.
Unknown tokens, variants, or incompatible utilities fail with source diagnostics.

Match surfaces, borders, typography, spacing, icon geometry, radii, shadows,
focus rings, and transitions against the pinned source. Use Lucide XML definitions over the core path renderer for consistent icons;
existing platform-symbol names remain available to ordinary ReloUI users. Icon
importing and runtime validation are specified in Section 7.

Native accessibility sets practical geometry constraints. A compact visual
button can retain a larger hit target only where layout reserves enough space;
adjacent targets must never overlap ambiguously. At large text sizes, controls
grow rather than clip. Desktop hover maps to pointer hover when present; touch
users get explicit press/long-press access. Record each intentional deviation in
the coverage ledger and review it with matching screenshots.

## 6. Complete catalog allocation

This table accounts for the 57 included entries in the observed catalog. “XML” means
appearance, anatomy, and ordinary state scripts are copied definitions; it does
not claim zero native work in the underlying core primitives. Every row also
includes its exported subparts in the release inventory.

| Component(s) | Implementation approach | Essential behavior / native work |
| --- | --- | --- |
| Accordion, Collapsible | XML over semantic Pressable + retained conditional content | Single/multiple expansion, disabled items, expanded/control relationship, animation |
| Alert | XML Icon + text layout | Severity styling, optional accessible announcement |
| Alert Dialog, Dialog | XML content over Popup | Modal focus, title/description, explicit cancel/confirm and close |
| Aspect Ratio | XML wrapper over core ratio layout | Width-constrained measurement and content clipping |
| Attachment | XML Image/Icon/Progress/actions | Upload-state presentation, independent actions; host owns picking/uploading |
| Avatar | XML over image status/fallback support | Pending/error fallback and consistent clipping |
| Badge | XML Text/Row | Variants and optional interactive semantics |
| Breadcrumb | XML navigation row | Current-page semantics, separators, overflow menu |
| Bubble | XML text/layout + shape primitives | Direction/variant geometry and content customization |
| Button, Button Group | XML Pressable + content/parts | Variants/sizes, loading/icon content, focus/disabled states, joined edges |
| Calendar | XML grid, headings, day selection | Bounded support engine produces locale-aware month cells; single/multiple/range values |
| Carousel | XML over existing paging + scroll improvements | Previous/next, responsive page sizing, accessible status; no forced autoplay |
| Checkbox | XML visuals over core checkable primitive | Boolean/mixed state, Space activation, native screen-reader semantics |
| Combobox, Command | XML editor/list/selectable rows/Popup | Query engine, ranking/filter policy, active option, keyboard selection, empty/loading |
| Context Menu, Dropdown Menu | XML items over Popup + focus group/gestures | Submenus, check/radio items, disabled/destructive states, shortcuts, dismissal |
| Date Picker | XML trigger + Popover + Calendar | Controlled date/range, display formatting, constraints, keyboard/focus |
| Direction | XML wrapper over generic direction scope | Local RTL/LTR layout and icon mirroring where appropriate |
| Drawer, Sheet | XML edge Popup composition | Placement, drag thresholds, detents where documented, safe area and keyboard |
| Empty, Field | XML layout/slots | Empty-state anatomy; field grouping, label/helper/error relationships |
| Input, Input Group, Textarea | XML wrappers around native editors | IME/selection/autofill preserved, addons/actions, placeholder and error styles |
| Input OTP | XML shell over specialized native editor | One real editing buffer; paste/autofill/selection/backspace with visual slot customization |
| Item | XML content/actions/media layout | Variants, composition, link/press semantics without nesting conflicting targets |
| Label | XML semantic text | Label associations |
| Marker | XML Icon/Text/layout parts | Catalog-specific marker variants/parts and accessible meaning |
| Message | XML content/actions using RichText or ordinary slots | Structured/streamed content, status and part customization; host owns AI services |
| Message Scroller | XML controls over List/Scroll extensions | Opt-in follow edge, interruption, prepend/resize anchor preservation, explicit jump |
| Navigation Menu, Sidebar | XML layout/menu/Popup | Active item, collapsible groups, mobile presentation, keyboard access |
| Pagination | XML Button group | Current/disabled navigation, ellipsis and accessible page names |
| Popover | XML over anchored Popup | Placement, collision handling, close requests and focus restoration |
| Progress | XML track/indicator over determinate primitive | Value/max, indeterminate mode and accessible progress |
| Questionnaire | XML fields, choices and navigation | Controlled answers, progress, validation feedback and editable steps |
| Radio Group | XML items over core choice/group semantics | Single value, roving keyboard focus and explicit labels |
| Resizable | XML panels over generic splitter/drag primitive | Min/max sizes, pointer/keyboard/accessible resizing and persisted controlled sizes |
| Scroll Area | XML Scroll + core scrollbar support | One scroll owner, orientation and styleable indicators |
| Select | XML styled trigger/list over Popup + focus group | Single selection, labels/groups, search/typeahead, scrolling; no native system-select wrapper |
| Separator | XML wrapper over core Divider orientation | Decorative/semantic separator, horizontal/vertical |
| Skeleton, Spinner | XML shape over generic motion recipes | Reduced-motion fallback; no timer scripts |
| Slider | XML shell over core range primitive | Single/range thumbs, steps, constraints, keyboard and accessible adjustment |
| Switch | XML visuals over generic binary control extension | Boolean value with styleable track/thumb; do not expose fixed UISwitch geometry |
| Table | XML shared-track layout + semantics | Header/body/footer/caption, row/column associations, horizontal overflow |
| Tabs | XML tab list/panels over SelectionGroup | Controlled value, activation mode, orientation, panel focus and retained state |
| Toast | XML notification cards over native presentation/timing service | Queue, duration, pause, action, dismissal, announcement, bounded session lifetime |
| Toggle, Toggle Group | XML Pressable + selected/group semantics | Pressed-state buttons; single/multiple selection; independent from core Toggle switch |
| Typography | XML Text/RichText parts | Headings, paragraphs, lists, quotes, inline/block code, links and tables |

Additional compatibility recipes: `form` supplies field composition and explicit
submit/error events without React Hook Form, Zod, or TanStack dependency;
`sonner` maps familiar toast composition onto the same notification service.
These are proposed scope additions, not extra entries in the current catalog.

### Complex components must stay honest

**Calendar:** use exact date strings (`YYYY-MM-DD`) with explicit calendar,
locale, week-start, month, timezone/today inputs. Avoid locale-dependent implicit
parsing or treating a date as a UTC timestamp. A small support action such as
`uiCalendar.page` returns a bounded grid with labels, keys, disabled status, and
next/previous month. XML draws every cell. The server provides the first page;
local month changes need no network. Range/multiple selection uses explicit
support transformations because the current language cannot mutate collections
or calculate date ranges. Provide matching Kotlin/Swift projection fixtures.

**Command and Combobox:** a bounded action such as `uiQuery.match` returns
JSON projections for local filtering/ranking. The server supplies initial rows;
user query changes run the local helper with `on-change.latest`. Define stable
item IDs, locale/normalization policy, disabled options and score ordering. Also
support a documented remote-query mode emitting requests to existing host
services. Do not silently fetch or change modes. XML renders the list and rows;
application-specific query logic is not a downloaded callback.

**Table:** preserve basic table anatomy, shared column tracks, accessible row/cell
relationships and horizontal overflow. Sorting/filtering/paging/virtualized Data
Table machinery and plotting adapters are excluded from this release. This
reduces native support and avoids introducing scoped slots prematurely.

**Input OTP:** several independent TextFields break paste, autofill and IME.
Use one editor and selection model. A proposed specialized adapter can provide
managed slot hosts using the core child-hosting contract, while XML determines
slot chrome, spacing, grouping, separators, and active/invalid states. Its text
buffer remains a string to preserve leading zeros. Never automatically submit
or contact a verification service without the application's explicit handler.

**Toast timing:** native scheduling stays in the support/presentation
layer, not server scripts. Queue and resources belong to the mounted session,
with limits, detach/close cleanup, reduce-motion and announcement policy.

## 7. Lucide imports and secure server-defined icons

**Recommendation:** extend the existing generic ReloUI `Icon` primitive with a
validated path-data mode. Preserve `name="heart"` and its current platform-symbol
behavior; require exactly one geometry source, `name` or `paths`. Lucide uses
`paths`, so applications can add any imported Lucide icon without a new native
registration, bundled image, or client release once path rendering is installed.

The [SVG path specification](https://www.w3.org/TR/SVG2/paths.html) defines the
geometry commands separately from the rest of SVG. Implement that geometry
grammar with explicit limits; do not implement a general SVG document renderer.
An icon receives paths as JSON strings, not arbitrary XML, HTML, CSS or a URL.
The core parser builds immutable platform-free path commands; UIKit/Android draw
those commands using native paths. No WebView, script engine, DOM or network
loader participates in rendering.

### CLI and authoring workflow

```sh
relo-components icon add heart chevron-down search
relo-components icon list
relo-components icon diff heart
relo-components icon update heart --dry-run
```

The registry pins a Lucide release and integrity hashes. The command copies, for
example, `server/ui/icons/RcIconHeart.xml`, plus origin/license metadata. Component
items declare icon dependencies; adding `dialog` also copies its close icon once.
Downloaded input is data from the configured trusted registry, never a script
or arbitrary URL to execute. Do not query the icon registry at client runtime.
Local changes and icon updates follow the same diff/merge policy as components.

Lucide's [SVG conventions](https://lucide.dev/contribute/icons/code-conventions)
already use a small shape vocabulary. The importer accepts only the standard SVG
root and allowed geometry elements/attributes, validates them, and converts lines,
polylines, polygons, circles, ellipses and rounded rectangles into paths. Preserve
the source path geometry and round cap/join treatment; do not rasterize icons.
Reject unexpected elements/attributes rather than silently stripping them.
DTD/external entities, transforms, style attributes, references and active content
are rejected even for supposedly trusted registry input.

Lucide's [design specification](https://lucide.dev/contribute/icons/specification)
uses a 24-unit canvas, 2-unit strokes and rounded joins/caps. Copied definitions
encode those defaults, and applications can change tint, size and stroke width.
Carry the applicable ISC and Feather-derived MIT notices from
[Lucide's license](https://lucide.dev/license) into copied assets.

Example CLI output, **proposed Icon props**. The geometry below illustrates the
format; the importer copies the exact path from the pinned Lucide source:

```xml
<Component name="RcIconHeart" props="label=null, strokeWidth=2">
  <Icon bind-paths="['M 20.84 4.61 A 5.5 5.5 0 0 0 13.06 4.61 L 12 5.67 L 10.94 4.61 A 5.5 5.5 0 0 0 3.16 12.39 L 12 21.23 L 20.84 12.39 A 5.5 5.5 0 0 0 20.84 4.61 Z']"
        bind-viewBox="[0, 0, 24, 24]" bind-strokeWidth="props.strokeWidth"
        fill="none" stroke="currentColor" lineCap="round" lineJoin="round"
        bind-label="props.label" class="w-6 h-6" />
</Component>
```

Usage:

```xml
<RcIconHeart class="w-4 h-4 text-rc-muted-foreground" />
<RcIconHeart label="Favorite" bind-strokeWidth="1.5" class="w-5 h-5" />
```

`label=null` requires an additive nullable-label contract for path icons:
unlabeled icons are decorative; nonempty labels expose one accessible image.
An icon inside a labeled button is usually decorative. Its geometry remains
noninteractive; use Pressable to make an accessible action. RTL mirroring is an
explicit opt-in for directional icons, not a default for every icon.

The same primitive accepts application-authored icon paths directly. The props
are a finite contract: a list of path strings, a four-number `viewBox` (default
`[0,0,24,24]`), stroke width, fill/stroke enums (`none`/`currentColor`), fill rule,
cap/join enums, label, and validated classes. Tint comes from the resolved native
foreground token; `currentColor` is an enum value, not a CSS evaluator. No
per-path URL paints, arbitrary attributes, resource references or executable
content are permitted. Keep inherited tint dynamic when theme/traits change.

### Runtime threat model and initial limits

Treat every delivered path, including compiler-produced paths, as untrusted.
Client validation is required even if the CLI validated the source. The main
risks are parser bugs, numeric overflow, resource exhaustion, and expensive draw
geometry; script/reference features are excluded from the accepted data model.

| Boundary | Required rule |
| --- | --- |
| Input model | Only typed geometry/style props; no `svg`, `src`, `href`, raw markup, base64 document, CSS or external resources |
| Path grammar | Allow only SVG `M/L/H/V/C/S/Q/T/A/Z` and lowercase forms with exact argument counts/flags; consume all input; reject unknown commands and trailing garbage |
| Numbers | Finite values only, bounded before and after relative expansion, reflection and arc conversion; reject overflow/underflow that produces degenerate scaling |
| Geometry | Normalize to bounded move/line/curve/close operations; expand arcs with a fixed maximum number of segments, never unbounded adaptive subdivision |
| Complexity | Initial per-icon limits: 16 KiB aggregate path text, 64 paths, 2,048 normalized segments, and 32 KiB canonical geometry; benchmark and tighten before release |
| Coordinates | Initial absolute coordinate/control/radius bound 4,096; viewBox origin within that bound and dimensions from 1 through 4,096; stroke width finite from 0 through 32 |
| Layout/drawing | Fit/center into bounded icon layout; clip to its bounds; no filters, masks, gradients, animations in path data or arbitrary offscreen rasterization |
| Session work | Charge parsing/normalization allocations and operations to core preparation budgets across all icons, not only per icon; checked loops and cancellation |
| Cache | Cache immutable validated geometry by content/geometry props; bounded LRU, 64 entries / 512 KiB maximum; never cache resolved tint or unbounded combinations of traits/sizes |
| Failure | Source-located invalidArguments/limitExceeded; initial invalid icons fail preflight/preparation, and bad dynamic updates retain the last coherent render |

The proposed constants are conservative starting limits, not a verified security
claim. Audit the implementation and compare normalized commands on both
platforms. A platform SVG library must not receive the raw strings to parse via
a more permissive grammar. Render only the already validated command buffer.
No icon path can cause filesystem/network access or invoke host actions.

Arc normalization needs particular attention: validate radii/flags, guard every
intermediate calculation, handle degenerate arcs and zero-length segments
consistently, and reject an operation if bounded normalization cannot represent
it safely. Enforce parser progress on malformed input. Schema validation cannot
replace these numeric and complexity checks.

### Security acceptance tests

- Import the pinned Lucide catalog and compare normalized commands/rendered
  samples, including arcs, circles, rounding and multiple subpaths.
- Reject script/foreignObject/image/use/style/filter/mask/animation elements,
  event attributes, URL paint values, XML entities, remote references and unknown
  props, both at import and in applicable delivered-input validation.
- Fuzz the core path parser with truncated commands, compact number forms,
  repeated separators, invalid arc flags, nonfinite/extreme values, relative
  overflow, empty input and malformed Unicode. Prove bounded work/progress.
- Exercise segment/byte/cache/session limits, path churn and repeated invalid
  updates. A thousand small icons must not bypass total preparation budgets.
- Verify that tint/size/traits update without reparsing unchanged geometry, icons
  cannot paint beyond their bounds, and accessibility matches label semantics.

Security validation belongs to ReloCore and the platform renderers, so any
server-authored icon benefits from it, not just Lucide imports.

## 8. XML examples

Use the `Rc` prefix for public template names. Existing native names cannot be
shadowed; `<Button>`, `<Toggle>`, `<Progress>`, and structural `<Empty>` already
have meanings. Exported parts use names such as `RcCardHeader`, `RcDialogTitle`,
and `RcTabsTrigger`; package-only native registrations use a separate prefix.
The CLI may rename definitions and references consistently at copy time, but
never overrides existing definitions or native registrations implicitly.

### A. Card: uses the current contract

This definition requires no new syntax or native support:

```xml
<Component name="RcCard">
  <Column class="bg-card text-card-foreground border border-border rounded-xl p-6 gap-6 shadow-sm">
    <Slot />
  </Column>
</Component>
```

An application selects this file in its server bundle and invokes it:

```xml
<RcCard class="rounded-lg p-4 gap-4">
  <Column class="gap-1">
    <Text text="Create project" class="font-headline" />
    <Text text="Deploy your next project in one click."
          class="font-callout text-muted-foreground" />
  </Column>
  <Button title="Create" on-press="emit create" />
</RcCard>
```

The invocation overrides the root's radius, padding, and gap. The final library
substitutes the selected `rc-*` tokens and exports header/content/footer parts;
this example demonstrates today's composition, not final visual parity.

### B. Button: XML over an extended Pressable

**Proposed:** requires generic recipes/tokens and Pressable control states. The
record lookup used to select classes is already supported; no ternary/function
syntax is introduced.

```xml
<Component name="RcButton"
           props="label, variant='default', size='default', enabled=true">
  <Pressable bind-label="props.label" bind-enabled="props.enabled"
             bind-class="'rounded-control font-button ' +
               {default: 'rc-button-default', outline: 'rc-button-outline',
                secondary: 'rc-button-secondary', ghost: 'rc-button-ghost',
                destructive: 'rc-button-destructive', link: 'rc-button-link'}[props.variant] + ' ' +
               {default: 'px-4 py-2', sm: 'px-3 py-1.5', lg: 'px-6 py-3',
                icon: 'p-2'}[props.size]"
             on-press="emit press with event">
    <Row class="items-center justify-center gap-2">
      <Slot>
        <Text bind-text="props.label" />
      </Slot>
    </Row>
  </Pressable>
</Component>
```

Usage:

```xml
<RcButton label="Continue" variant="outline" class="rounded-full"
          on-press="emit continued" />

<RcButton label="Add to favorites" size="icon" on-press="emit favorite">
  <RcIconHeart class="w-4 h-4" />
</RcButton>
```

The final variant inventory also includes the selected reference's xs/icon sizes.
Recipes ensure inherited content foreground, true font weights, focus/disabled
states, and nonoverlapping native hit sizing. Fill content executes in caller
scope. A required label keeps icon-only buttons accessible. `bind-enabled="false"`
passes a boolean to a template; plain `enabled="false"` would be a string under
the existing untyped template-prop rules. Invalid variants produce a diagnostic,
not a silent default.

### C. Dialog: XML content with generic native presentation

**Proposed:** requires Popup and theme recipes. The caller owns open state; slots
do not need access to private dialog state.

```xml
<Component name="RcDialog" props="value, title, description='', contentClasses=''">
  <Popup mode="modal" bind-value="props.value"
         bind-label="props.title" bind-description="props.description"
         on-change="emit change with event">
    <Column bind-class="'bg-rc-popover text-rc-popover-foreground border rounded-xl p-6 gap-4 ' + props.contentClasses">
      <Text bind-text="props.title" class="font-headline" />
      <Text if="props.description != ''" bind-text="props.description"
            class="font-callout text-rc-muted-foreground" />
      <Slot />
      <Slot name="footer" />
    </Column>
  </Popup>
</Component>
```

Usage, with both definitions bundled by the server:

```xml
<Column state="{dialogOpen: false, name: ''}">
  <RcButton label="Edit profile" on-press="set dialogOpen to true" />
  <RcDialog model="dialogOpen" title="Edit profile"
            description="Make changes to your profile here.">
    <TextField label="Name" model="name" />
    <Fill slot="footer">
      <Row class="justify-end gap-2">
        <RcButton label="Cancel" variant="outline"
                  on-press="set dialogOpen to false" />
        <RcButton label="Save"
                  on-press="emit save with {name: name}; set dialogOpen to false" />
      </Row>
    </Fill>
  </RcDialog>
</Column>
```

`model` forwards the native dismissal request through the existing template event
convention. Popup resolves initial/return focus through its documented focus
policy; anchored versions use local refs. Alert Dialog reuses presentation and
changes dismissal policy/content anatomy in XML.

### D. Calendar: local behavior with a bounded support action

**Proposed excerpt**, inside RcCalendar's isolated definition scope. `page` is
initialized from an explicit `initialPage` prop; it contains the first server
projection. `uiCalendar.page` is registered by the one native support install.

```xml
<Column state="{page: props.initialPage}">
  <Row class="justify-between items-center">
    <RcButton label="Previous month" variant="ghost"
              on-press="call uiCalendar.page with {month: page.previousMonth, locale: props.locale, weekStart: props.weekStart} into previous; set page to previous" />
    <Text bind-text="page.title" class="font-button" />
    <RcButton label="Next month" variant="ghost"
              on-press="call uiCalendar.page with {month: page.nextMonth, locale: props.locale, weekStart: props.weekStart} into next; set page to next" />
  </Row>
  <!-- The full definition draws weekday headings and keyed cells in a core grid,
       and emits change {value: date} on selection. -->
</Column>
```

This avoids inventing date methods or mount-effect commands in the language.
The same support-action pattern handles command filtering.
The production API must explicitly document constraints/today/timezone and
controlled-page refresh behavior; this excerpt only illustrates the ownership
boundary. `updateData` does not reinitialize the local page, as today.

## 9. CLI, copying, bundling, and updates

Use a server-authoring CLI named `relo-components`, distributed independently of
the native SDK. A small Python implementation is the initial recommendation for
this repository; its **output remains language independent**. It does not require
Node in a mobile app or Python in a non-Python application server. Alternative
distribution wrappers can follow after the CLI implementation choice is confirmed.

Proposed workflow:

```sh
relo-components init --backend generic --path server/ui
relo-components add button card dialog input
relo-components add calendar date-picker select command
relo-components icon add heart chevron-down search
relo-components list
relo-components diff button
relo-components build --entry server/ui/screens/settings.xml --out artifacts/settings.source.xml
relo-components check
relo-components update button --dry-run
```

`init` writes configuration plus editable theme assets, and prints the exact native
dependency/registration needed. It does not silently modify Xcode/Gradle projects.
`add` resolves transitive **authoring-time** dependencies, copies all exported
parts of an item, assets and attribution, checks naming collisions, and records
versions/content hashes. Applications own the copies and commit them normally.
Registry release items resemble shadcn's
[file/dependency registry model](https://ui.shadcn.com/docs/registry/registry-item-json),
but use a Relo schema rather than pretending React registry files can run natively.

Application configuration records registry release, prefix, destination paths,
theme, and optional backend adapter. The lock file records original hashes,
dependency versions, minimum core/support package versions, and native names.
Registry items list XML files/exports, dependency items, theme/asset dependencies,
licenses, and capability requirements. These are tooling metadata, not a new
mandatory wire manifest or client compatibility handshake.

`build` assembles a deterministic transitive source graph and emits definitions
once plus one explicit root. It rejects cycles, duplicate names, unresolved XML
references, malformed definitions, and missing assets. Emit source-origin sidecars
under `artifacts/`; SDK preflight still validates native registrations and runtime
values. Source tooling must share/export contract validation metadata from core
rather than maintain an unrelated grammar.

Servers may use this build command or their own partial/include machinery. In
the existing shared Python backend, integrate selected copied paths into
`backend/app/ui/catalog.json` and `app/documents.py`'s assembly flow, or add a
shared resolver used by that flow. Do not require platform-specific templates,
client imports, remote registry requests, or a new envelope. Screens still return
`{source, data}` and use the existing transport/ETag policy.

Updates compare the installed base, application-edited copy, and new release.
Show a diff first; preserve local edits through an explicit merge or new staged
files. Never overwrite edited files or unrelated files by default. An explicit
overwrite option affects only the selected reviewed component files. Validate
all registry destinations within configured roots, write atomically, and treat
registry data as files/metadata, never executable installation scripts.

Package/native compatibility is explicit: CLI checks the declared target
core/support versions at build time and emits a release support report. New
native capabilities require a client update; new XML compositions of installed
primitives do not. Applications targeting older installed clients select compatible
source using their existing release metadata or fallback. Locking server copies
does not update already-installed clients.

## 10. Implementation sequence after approval

1. **Pin the reference and contracts.** Apply the confirmed choices, approve the full
   parts/variants ledger, specify proposed primitives and compatibility rules,
   and update the technical design before protocol work.
2. **Prove the architecture with a vertical slice.** Package boundaries, CLI
   init/add/build, RcTheme, Button/Card/Field/Input, controlled Checkbox, Dialog,
   and CLI-imported Lucide icons. Demonstrate copying/customizing files and
   installing the native support package once on iOS. Add shared core fixtures
   as the future Android parity target.
3. **Complete generic mechanics.** Presentation/children/focus, selection groups,
   gestures, range, layout, editor semantics, icons, and motion in UIKit. Preserve
   existing Android contracts and express new behavior in platform-free shared
   fixtures so it can be implemented on Android in the next release.
4. **Deliver simple compositions.** Display/typography, fields, groups, expansion,
   tabs, navigation and notification parts. Validate reference appearance as each
   item lands rather than waiting until the end.
5. **Deliver complex compositions and measured exceptions.** Calendar/date,
   query/select, OTP, basic Table, resizable surfaces and chat scrolling.
   Review the necessity of each native exception against the primitive budget.
6. **Audit iOS coverage and publish.** No missing catalog rows/subparts, documented
   native equivalents, upgrade/copy workflow, package publication, versioned
   reference assets, and all iOS acceptance evidence.
7. **Implement Android parity.** Add the matching renderer primitives and single
   support artifact; consume the same XML and shared fixtures, then capture and
   validate Android behavior/appearance using the repository scripts.

These phases implement the full approved catalog; phases are not an implicit
reduction to a permanent subset. No implementation timetable or performance
number is promised before the vertical slice measures the new mechanisms.

## 11. Validation and completion criteria

Use `scripts/android` and `scripts/ios` for platform work. Maintain Android minSdk
24, compileSdk 36, JDK 17, JVM target 11, and iOS 16. Keep generated bundles,
reference captures and diffs under ignored build directories or `artifacts/`.
Keep credentials, caches, SDKs, signing material and DerivedData out of commits.

The coverage ledger has one row per public part and variant, with upstream
reference, XML files, required core/support capabilities, local-state/model
contract, screenshot scenarios, interaction tests, and intentional deviations.
“Complete” requires evidence, not only a registry item with the right name.

| Layer | Acceptance evidence |
| --- | --- |
| Shared contract | Parser/validation, model-before-handler, caller slot scope, keyed state, static dependency checks, unknown-prop rejection, bounded data projections |
| Native mechanics | Focus/keyboard/IME, accessibility roles/relationships, gesture/scroll arbitration, modal nesting/dismissal, detach/reattach/close and stale-task cleanup |
| Components | Variants/sizes, controlled changes, disabled/invalid/selected states, retained versus removed content, calendar boundaries, query ordering, OTP editing and basic table semantics |
| CLI/backend | Dependency deduplication, deterministic copies/bundles, paths/collisions, missing native capabilities, custom-copy preservation, upgrades, complete responses outside this repository |
| Icon security | Import allowlist, grammar/numeric fuzzing, shared normalized geometry, hostile-input rejection, bounded work/memory/cache, coherent failures and no resource loading |
| Visual | Light/dark, reference-normalized captures, phone/tablet widths, RTL, large text, focus/hover/pressed/invalid; inspect measured geometry and readable images |
| Performance | Popup/gesture responsiveness, query/calendar projection bounds, icon parsing/drawing, list recycling, retained state/memory and cancellation on representative supported devices |

Use real Android/iOS rendered screenshots, plus measured bounding boxes and
human review against the pinned web reference. Pixel equality across different
font rasterizers is not an appropriate sole gate. Record acceptable deviations
per part and review unexplained geometry/style mismatches. Native accessibility
and editing tests are necessary even when screenshots look correct.

The vertical slice must specifically prove that applications can add a component
by copying server definitions, customize it without native application code,
keep definitions portable for Android, preserve a draft during a theme/data
update, dismiss/restore focus correctly, and reject unsupported documents before
partially mounting them.

## 12. Approval boundary and main tradeoffs

Approve this approach before creating the package, CLI, new primitives, or full
component implementations. The design proposes a few core extensions substantial
enough to deserve review: native child hosting/presentation, portable semantics,
theme recipes, and secure path icons. They are the foundation for keeping the catalog
editable in XML.

The principal tradeoffs are a larger reusable primitive vocabulary; explicit
controlled composition rather than identical React APIs; bounded native
exceptions for editing and catalog-specific algorithms; and documented native geometry
adjustments for accessibility. Existing format/delivery semantics, host navigation,
and server ownership remain the foundation.

The platform, exclusions, neutral appearance, portable output, and Lucide path
icon direction are confirmed. Approval of this design is the remaining gate;
package publication coordinates and the CLI distribution wrapper can be finalized
during the first implementation phase.
