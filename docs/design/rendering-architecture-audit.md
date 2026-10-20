# Rendering architecture audit and proposed redesign

Date: 18 October 2026. Status: historical audit and migration proposal.
Implementation and validation are recorded in the
[retained renderer release report](../testing/shared-renderer-release.md).
The findings below describe the audited revision, before migration.
Audited ReloUI revision: `94fbab2118e1572cada72e3e733b5859bbb38091`.

The recommendation is to build a retained Rust presentation engine: incremental
evaluation, stable node storage, shared reconciliation, tree layout, and animation
planning, with small platform renderers. Use Taffy for supported CSS layout
algorithms. Take architectural ideas from native-shell-tree, but keep ReloUI's
runtime and contracts rather than adopting that crate directly.

This addresses the current distribution of responsibilities, rather than adding
another layer of caches. No speedup or bundle-size improvement from this proposal
has been measured yet. Adoption gates below require an executable comparison.

## Requirements confirmed during the audit

- A major internal rewrite is acceptable; public API changes need a concrete benefit.
- Keep the existing XML and Tailwind-style styling/layout authoring approach.
  Where existing behavior differs from CSS/Tailwind, prefer alignment unless a
  documented reason justifies a difference.
- Keep platform views, text measurement, controls, accessibility, scrolling, and
  custom host views. React remains optional and wraps the DOM renderer.
- Prioritize richer layouts and interruptible property/layout animations on all
  platforms. True size/spacing animations must continue moving siblings through
  layout; transform animations remain a separate, cheaper option.
- Preserve host-owned navigation/services, native editing buffers, typed host
  registrations, and transactional input validation.
- The project is still pre-release. Migrate shared templates and all SDKs together;
  a second legacy layout mode is unnecessary solely for deployed-client compatibility.

Inventory and document every intentional behavior change, updating the format-1
specification and fixtures together before its stable release. Omitted `format`
remains 1; it must never mean the installed SDK's newest arbitrary semantics.

## What the current implementation actually shares

```mermaid
flowchart LR
    Input[Input or host update] --> Runtime[Rust script runtime]
    Runtime --> Prepare[Root preparation with subtree caches]
    Prepare --> Graph[Candidate graph and compact reuse references]
    Graph --> Decode[Swift / Kotlin / TS validation and graph decoding]
    Decode --> Reconcile[Separate platform reconcilers]
    Reconcile --> Measure[Separate recursive measurement orchestration]
    Measure --> Flex[Small shared Rust flex calculations]
    Flex --> Measure
    Measure --> Views[Platform geometry and paint]
```

The engine already has valuable foundations: immutable compiled documents,
stable logical identity, staged candidates, native prop decoding before commit,
shared expression/script semantics, retained immutable branches, and a shared
spring sampler. Reuse those foundations.

The important distinction is that shared flex arithmetic is not a shared layout
tree. Rust currently receives one container's numeric inputs; it does not own
the persistent hierarchy of constraints, intrinsic measurements, or final frames.

## Findings, in priority order

### 1. Measurement and layout orchestration are still implemented three times

Evidence:

- [Rust flex solver](../../rust/relo-core/src/layout.rs): `Request`, `plan`,
  `PreparedLayout`, and `finish` distribute a single container's children.
- [DOM renderer](../../web/packages/web/src/dom/renderer.ts): `measure` owns
  intrinsic probes, grid/overlay/scroll/split cases, final proposals, and geometry
  writes. Flex containers serialize a request into Wasm for `flex_measure`, then
  again for `flex_finish`. The latter decodes the request and recomputes its plan.
- [Android FlexViewGroup](../../android/relo-views/src/main/kotlin/com/relo_ui/views/layout/FlexViewGroup.kt):
  `onMeasure` and `measureContent` orchestrate child probes, constraints, and final
  measurements. The [Kotlin bridge](../../android/relo-core/src/main/kotlin/com/relo_ui/core/layout/SharedLayout.kt)
  caches numeric requests, while each container separately caches native proposals.
- [UIKit renderer](../../ios/Sources/ReloUIKit/Renderer.swift): `measure`,
  `gridSize`, `flexSize`, `layoutSubviews`, and `layoutFlex` repeat the orchestration.
  Measurement and placement can each invoke the flex bridge.

Consequence: a new layout or measurement rule requires coordinated platform
changes. Deep trees can repeatedly probe descendants at different constraints.
The recent caches reduce that work, but correctness depends on several separate
invalidation models. This is the strongest case for a shared retained layout tree.

### 2. Preparation is cached root expansion, not dependency-driven evaluation

[Preparation](../../rust/relo-core/src/preparation.rs) still starts at the root,
constructs metadata maps, resolves anchors, and counts the resulting graph.
Primitive and isolated component caches help, but component hits require equal
environments and full private states. Caller-authored fills disable expansion
reuse. Host-reading expansions compare the complete host snapshot.

Consequences: changing a small binding can still visit substantial unrelated
structure; cache hits copy metadata back into new maps. Fine-grained subscriptions
and retained instances would make work follow actual dependencies. Replacing the
layout solver alone would leave this cost intact.

### 3. Compact graph transport reduces bytes but still reconstructs identity

`Stage::compact_update` indexes the old graph and determines reusable branches.
[TS decode](../../web/packages/web/src/core/session.ts) indexes the previous graph
again and compares props/native inputs through JSON strings. Swift and Kotlin
also rebuild host graph indexes and preserve revisions on equality. Platform
reconcilers then discover changes again; native render passes include additional
whole-graph scans for removed nodes, tables, labels, text transitions, and motion.

Consequence: an unchanged subtree can avoid mounting work while still paying for
bookkeeping around it. A Rust-owned change set can eliminate repeated discovery.
Binary encoding by itself would only address part of this problem.

### 4. Logical nodes and mounted wrappers are too tightly coupled

The DOM creates an element per mounted node, UIKit uses `MountedNode` wrappers,
and Android creates layout/container views for structural nodes. Some wrappers
are required for clipping, semantics, gestures, transforms, refs, or custom views;
others only express layout.

Separate logical identity, layout participation, and physical view ownership.
Conservative view flattening could reduce native traversal/drawing overhead, but
the eligible count and actual benefit must be measured on the three benchmark
screens. There is no basis yet for predicting a percentage reduction.

### 5. Spring physics are shared; animation ownership and scheduling are not

[Rust motion](../../rust/relo-core/src/motion.rs) already supplies sampling and
retargeting. DOM `MotionCoordinator`, Android `MotionPresentation`, and UIKit
`NodeMotion` separately manage targets, lifecycle presence, geometry rebasing,
foreground inheritance, visibility, and layout invalidation.

Geometry animation currently feeds back through the platform measurement path.
The DOM clears measurement proposals while layout channels run. Native code
distinguishes target/natural measurements from animated allocations. These are
real semantic requirements, but spreading them through renderers makes extensions
hard to reason about and test.

### 6. Render virtualization does not eliminate logical list expansion

Rust's `List` expansion evaluates every entry and produces every logical row.
The DOM windows mounted rows afterward; `captureList`, `listWindow`, and
`measureList` scan all children to derive anchors and offsets. Native recycling
also does not make preparation lazy.

A large-list architecture needs separate item identity/state, row evaluation,
measurement, and mounted windows. Making evaluation lazy immediately would change
when validation errors, refs, state initialization, and resource limits occur.
Start by separating storage and using an indexed height structure; design any
change to evaluation semantics explicitly.

### 7. Several critical boundaries are difficult to explain in types

The DOM `Mounted.extra: Record<string, any>` holds unrelated layout, input,
scrolling, selection, and animation state. Native renderer files similarly mix
tree traversal, measurements, platform widgets, editing, accessibility, and
presence. Layout and motion plans cross some boundaries as stringly typed JSON;
platform motion code also knows numeric channel positions.

Replace these with small typed records and ownership rules. Splitting files
without changing ownership would make the same coupling harder to follow.

## What the measurements support—and what they do not

The [existing benchmark report](../testing/interaction-performance.md) supplies
the baseline; this audit did not rerun performance workloads.

| Evidence | Architectural implication |
| --- | --- |
| Chrome calendar: engine p95 16.7 ms, renderer 21.9 ms, nested layout 10.8 ms | Evaluation/transport and renderer/layout both warrant work. Layout alone cannot remove the whole cost. |
| Firefox calendar: engine 20 ms, renderer 49 ms, nested layout 24 ms | Repeated platform orchestration is a plausible optimization target; causality still needs a trace/prototype. |
| Chrome gallery/Airbnb editors and favorite still reach 56 ms warm p95 | Retain absolute interaction gates; reduced CPU must translate into visible response. |
| Android gallery callback interval p95 83.33 ms with main-thread CPU p95 1.32 ms | Obtain RenderThread/GPU/frame traces; the result does not establish a layout bottleneck. |
| UIKit scroll callback intervals 16.67 ms in the simulator | Preserve this result, but establish physical-device presentation performance separately. |

Renderer time includes nested layout. Phase p95s are not additive. Browser Event
Timing, native dispatch-to-layout, callback pacing, and physical input-to-display
are different measurements. Firefox keyboard samples remain insufficient for
some acceptance claims.

## Dependency assessment

### Taffy: use as the layout implementation behind a Relo-owned boundary

Reviewed the published **Taffy 0.15.0** source, VCS commit
`eb6450694f33e2b7413e40677f230ff63f0fc194`. Its layout algorithms, retained
tree/caches, and native leaf measurement hooks are a strong fit. It supplies
Flexbox, Grid, and Block algorithms and both a managed tree API and traits for
embedding algorithms into another tree. [Taffy API](https://docs.rs/taffy/0.15.0/taffy/),
[pinned source](https://github.com/DioxusLabs/taffy/tree/eb6450694f33e2b7413e40677f230ff63f0fc194).

Recommendation: depend on Taffy rather than maintaining another general flex/grid
solver. Start the comparison spike with `TaffyTree` to minimize integration work.
For the target retained engine, prefer its low-level traits over Relo's own stable
node storage if this avoids a duplicate tree and cleanly supports Relo's special
layouts. Choose the managed tree for production if the traits add more maintenance
than they remove; both must sit behind the same small `LayoutEngine` boundary.

Use explicit features: initially `std`, `flexbox`, `grid`, and `content_size`;
add `taffy_tree` for the managed-tree prototype. Enable block layout only when an
authored feature needs it. Do not pull in CSS parsing or all default algorithms
merely to consume typed styles. Measure compressed Wasm size and initialization;
adding Taffy is not inherently a size optimization.

Taffy is not an evaluator, reconciler, animation scheduler, native widget toolkit,
or virtual-list implementation. It also does not eliminate platform text probes.
Its synchronous layout API does not automatically provide resumable asynchronous
measurement or a worker-friendly main-thread view bridge.

### native-shell-tree: use as a design reference, not the production dependency

Reviewed the exact published **native-shell-tree 0.1.0** and
**native-shell-core 0.1.0** sources. The tree crate records VCS commit
`12465b8e701f073feeb5854074365bba45c79fed`; its manifest depends on Taffy **0.9**.
This is the crate at the supplied
[documentation URL](https://docs.rs/native-shell-tree/latest/native_shell_tree/),
not a claim that today's renamed upstream repository has the same implementation.

Useful patterns in the published implementation:

- Separate logical, layout, and native trees; native frames account for flattened ancestors.
- Stable integer handles and retained immutable descriptions.
- Dirty roots and batched host measurement before layout.
- Ordered mutation batches and a headless replayer that validates each operation.
- Keyed sibling reconciliation with an LIS-based reorder strategy.
- Separate layout roots for list rows and surface content.

Why not depend on it directly:

- `Tree::commit` takes native-shell descriptions, styles, surfaces, and a
  synchronous `Measurer`, mutates its tree, and returns its mutation vocabulary.
  Relo needs candidate validation/abort and its own host-owned surface semantics.
- Its control/editor contracts differ. For example, native-shell's controlled
  text protocol carries an event count; Relo's existing editing/model policy
  cannot be replaced by translating names alone.
- Changing kind or flattening eligibility destroys and recreates a subtree.
  Relo must protect focused editors, composition, refs, and animation continuity.
- The published text/component measurement maps have no entry/byte eviction
  bounds. Relo's long-lived sessions need bounded retention and explicit metrics.
- LIS selection does not make the complete implementation O(n log n): vector
  searches, insertions, and moves can still be quadratic on large reorders.

These are integration mismatches, not claims that the project is poorly designed.
Adopting it would entail substantial contract adaptation or a fork. Reimplement
the small relevant mechanisms under Relo invariants, or pursue an upstream generic
extraction if a prototype demonstrates a clear maintenance benefit. Preserve
license/attribution requirements for any copied code.

## Proposed target architecture

```mermaid
flowchart TD
    Event[Input / data / host update] --> Eval[Incremental evaluation and candidate journal]
    Eval --> Validate[Host prop decoding and candidate validation]
    Validate --> Commit[Commit retained Rust tree and change set]
    Commit --> Style[Typed resolved styles and dependency invalidation]
    Style --> Layout[Shared layout tree: Taffy plus special layout policies]
    Metrics[Platform intrinsic measurements] <--> Layout
    Layout --> Plan[Mount / semantics / frame / property changes]
    Plan --> Platform[DOM / UIKit / Android mutation applicators]
    Commit --> Targets[Shared animation targets and presence]
    Targets --> Tick[Shared clock and active animation sampling]
    Tick --> LayoutDirty[Layout channels: invalidate affected layout]
    LayoutDirty --> Layout
    Tick --> Paint[Paint / transform channels: presentation writes]
    Paint --> Platform
    Platform --> Viewport[Native scrolling and observed viewport changes]
    Viewport --> Window[List window and visibility updates]
    Window --> Layout
```

Use a few cohesive modules, not a crate for every box. A platform-free
`relo-presentation` crate is justified by independent tree/layout/animation tests
and its Taffy dependency; compilation and behavior execution remain in `relo-core`.
Platform handles and widgets never enter portable Rust values. An initial
implementation may establish these boundaries as modules before extracting them.

### Retained identity and incremental work

Keep separate identities for compiled template sites, logical instances, layout
nodes, and mounted views. Use generational integer handles internally; preserve
logical key behavior and source paths for diagnostics. Generation checks prevent
late input/measurement/animation callbacks from targeting a reused slot.

Retain instances and indexes across updates. Compile bindings into identifiable
evaluation sites and record actual read dependencies. Begin with conservative
scope/field versions; refine paths only where measurements justify it. A dynamic
index records dependencies on both its index expression and accessed collection.
Branch changes replace their dependency subscriptions. Slot/fill dependencies
must follow the caller's scope, not just the component receiving the slot.

Writes dirty subscribers; structure changes dirty the appropriate instance
boundaries. Preserve lexical lookup, error timing, state ownership, task
cancellation, and model-before-handler ordering. Cache hits must not silently
weaken current work/retained-value limits. If accounting changes, specify and test
the new resource contract separately. Use incremental retained-cost accounting
with a full recount oracle in tests.

### Typed styles and explicit invalidation

Compile utility syntax once into a typed style program. Resolve bindings, scoped
tokens, environment, and interaction variants into separate `LayoutStyle`,
`PaintStyle`, `TextStyle`, and `MotionStyle` records. Extend the existing Rust
contract registry with change-impact metadata rather than creating a second
independent vocabulary.

| Change | Required work |
| --- | --- |
| Toggle value, fixed-size editor text | Control/semantics update; no intrinsic invalidation unless adapter reports one |
| Text content or font metrics | Leaf measurement, ancestor layout dependencies, then changed frames |
| Background or opacity | Paint; no layout |
| Gap, width, grid tracks | Layout for affected dependencies, then changed frames |
| Keyed reorder | Structure and positions; preserve instances and native buffers |
| Scroll offset | Native scrolling, visibility/window work; evaluate only actual observers |

These are policies tested per primitive, not assumptions based on property names.
For example, an auto-growing custom editor can declare an intrinsic-size change.
Replace `Mounted.extra` with typed input, scroll, list, layout, and presentation
records, accessed by the module owning each record.

### One layout tree, with a precise native measurement contract

Lower `Row`, `Column`, equal-track `Grid`, and supported utilities into typed CSS
layout styles. Express Overlay, Split, scroll content, popup roots, and list rows
as explicit policies with shared tests. Do not translate every special case into
opaque platform callbacks or force a second recursive platform layout algorithm.

Measurements need known dimensions, definite/min-content/max-content constraints,
baselines, and revisioned context. Do not collapse all unconstrained requests into
one sentinel. Key cached results by content/style revisions, constraints, font
generation/scale, locale/direction, and adapter intrinsic revision as applicable.
Reuse the shaped text layout for drawing when the platform supports it. Bound
entry count and retained bytes. Keep logical coordinates distinct from physical
pixels; round absolute edges consistently, including flattened offsets.

Illustrative internal types, not a promised public API:

```rust
struct NodeHandle { slot: u32, generation: u32 }
enum AvailableSpace { Definite(f32), MinContent, MaxContent }
struct MeasureRequest {
    node: NodeHandle,
    content_revision: u64,
    environment_revision: u64,
    known_width: Option<f32>,
    known_height: Option<f32>,
    available_width: AvailableSpace,
    available_height: AvailableSpace,
}
struct IntrinsicMetrics {
    width: f32,
    height: f32,
    first_baseline: Option<f32>,
}
```

Initially execute layout synchronously on the platform UI executor, with no
session/runtime mutex held while invoking a host measurer. A separate presentation
owner and reentrancy guard can hold immutable requests and queue reentrant events
until the phase completes. Batch predictable text probes and cache exact results;
Taffy can still request constrained follow-up probes. Arbitrary host view
measurement stays on the UI thread. This avoids turning every measurement miss
into a synchronous worker-to-main-thread round trip.

A worker is a later option for compilation/evaluation or layout with complete
measurement data. It is not the first architectural optimization. An asynchronous
measurement API would require an explicitly designed retry/resume mechanism,
finite progress bounds, stale-result rejection, and ordered commits; stock Taffy
does not supply that scheduler.

### Transactions and mutation delivery

Keep prepare/decode/commit/abort. Journal touched retained entries or use
copy-on-write candidate storage. Failed candidates cannot update dependency
indexes, transport baselines, node generations, or committed measurement inputs.
Validate every affected custom input, including logically present offscreen
content under the current contract, before accepting a candidate.

Only a committed revision produces platform operations. A batch identifies the
session/attachment generation, expected base revision, and resulting revision.
Emit explicit changes instead of sending complete reconstructed graphs to each
renderer. Retain a full snapshot path for debugging, recovery, and compatibility
with graph observers; construct it lazily when requested where API contracts allow.

```rust
struct RenderBatch {
    attachment_generation: u64,
    base_revision: u64,
    revision: u64,
    operations: Vec<RenderOp>,
}
enum RenderOp {
    Create { view: NodeHandle, kind: ViewKind },
    Update { view: NodeHandle, patch: PropertyPatch },
    SetChildren { parent: NodeHandle, children: Vec<NodeHandle> },
    SetFrame { view: NodeHandle, frame: Rect },
    Retire { view: NodeHandle },
}
```

The sketch uses a complete child list for a changed parent to keep its contract
simple; the shared differ can emit indexed insert/move/remove operations when
operation counts justify them. Define a valid application order and test it with
a reference replayer. Minimize changed work before optimizing the encoding. Use
typed records first; add a binary/typed-array codec only after crossing/allocation
measurements. User payloads must retain binary64 numbers, exact key identity,
absent/null distinction, prop origins, and source spans even if frames use f32.

Do not merge away logical script checkpoints or reorder effects/commands as part
of batching. Define separately what can be coalesced for presentation. Custom
view callbacks are not generally reversible; preserve documented failure behavior
and a coherent fallback rather than promising rollback of arbitrary host code.

### Animation has its own retained state

Keep the existing Rust spring mathematics, value/velocity-preserving retargeting,
and reduced-motion policy. Move target ownership, presence, geometry rebasing,
active-channel tracking, and lifecycle planning into shared presentation state.
Use named typed channels internally; the packed numeric sampler remains an
implementation detail behind versioned bindings.

Maintain distinct target and presented layout values. Paint/transform channels
sample directly into presentation patches. Width/height/gap/padding channels
sample into layout inputs and recompute affected constraints: sibling motion is
real flow layout. Dependency propagation can legitimately reach a whole flex/grid
container; do not promise leaf-only recomputation. Layout-position transitions
can use a separate transform delta after target layout, without changing logical
geometry or conflating authored transforms.

Do not evaluate templates, reparse styles, marshal the full tree, or probe every
static view on each animation frame. Only active layout channels schedule layout.
Presence retains bounded exit resources after logical retirement and releases
them on settle, cancellation, replacement, and teardown. Retarget during exit,
resize during expansion, font changes, RTL, and reduced-motion changes all get
deterministic clock-driven tests. New gesture physics or timelines should plug
into this state model later, rather than being included in this migration.

### Flattening and scrolling

Flatten only statically safe layout-only containers initially. Materialize nodes
with paint, clipping, transform/opacity grouping, semantics, focus, gesture/hit
testing, refs/commands, native containment, scrolling, or lifecycle animation.
Unknown bound styles or possible state variants make a node ineligible unless
the compiler can prove safety. Keep the materialization choice stable across the
attachment where practical.

Do not copy native-shell-tree's flatten-status-change subtree reset. Logical
identity must survive materialization changes; any necessary native reparenting
requires focused-editor/IME and accessibility tests. Conservative eligibility is
preferable to silently losing native state.

Keep native scrolling independent of document turns when nothing observes it.
Use viewport revisions and an index of relevant visibility observers instead of
scanning every presentation. Update virtual row windows only at boundaries; use
an indexed height/prefix-sum structure for offset lookup and anchor maintenance.
Ordinary Scroll children remain eagerly mounted unless an explicit virtual-list
contract says otherwise. Preserve native momentum, paging, follow-end, nested
axis routing, clipping, keyboard focus, and accessibility order.

## CSS/Tailwind alignment and authoring API

Keep authoring familiar. A proposed extension would look like:

```xml
<!-- Existing syntax remains the normal path. -->
<Row class="gap-4 items-center">
  <Text text="Account" class="flex-1" />
  <Button title="Save" />
</Row>

<!-- Proposed utility additions; not supported by the current validator. -->
<Grid class="grid-cols-3 gap-4">
  <View class="col-span-2"><Text text="Main content" /></View>
  <View><Text text="Sidebar" /></View>
</Grid>

<!-- Preserve genuine flow animation through the existing API. -->
<Column show="data.expanded"
        class="transition-size overflow-hidden enter:h-0 exit:h-0">
  <Text bind-text="data.details" />
</Column>
```

Taffy's internal `Style` must not become the app developer API. Maintain a
documented supported utility subset, typed host adapters, and ordinary native/TS
registration types. Existing `Grid columns/gap` props can lower into the same
track model; define conflicts with utility classes explicitly, following the
existing invocation override policy. Responsive utilities can later resolve from
viewport/container dependencies before layout, without changing renderer code.

The migration needs a behavior ledger, not an assumption that existing classes
already mean exactly CSS:

| Area | Current evidence / migration decision |
| --- | --- |
| Automatic flex minimum | Current flex items default `minMain` to zero. Compare against CSS's content-based automatic minimum and overflow exceptions; migrate with fixtures and explicit `min-w-0`/`min-h-0` support. |
| Indefinite axes and `flex-1` | Parser represents zero basis as a fixed length; Android has an unbounded-axis special case. Establish CSS-compatible percentage-basis resolution centrally, including scroll content. |
| Grid | Current implementation is equal-width columns with per-row maximum height. Preserve that useful shorthand and extend with standard track/span semantics. Tailwind `grid-cols-N` uses `repeat(N, minmax(0, 1fr))`. |
| Percentages, aspect ratio, box sizing | Compare definite/indefinite constraints, min/max interactions, padding/border allocation, and rounding against browser reference fixtures. Do not label every difference a bug before comparison. |
| Utility precedence | Relo currently has source-order/recipe/invocation policies. Tailwind uses generated stylesheet ordering. Document and test the desired conflict policy; do not change precedence accidentally while adopting a solver. |
| Native hit targets, editors, accessibility scaling | Keep justified platform policy explicit. Distinguish a minimum hit region from the visible CSS box and account for native control chrome in measurement. |
| `show`, Popup, Scroll, Split and motion classes | These are Relo contracts beyond ordinary CSS utilities. Preserve behavior and explain their lowering. |

References: [Tailwind flex](https://tailwindcss.com/docs/flex),
[grid tracks](https://tailwindcss.com/docs/grid-template-columns),
[Preflight box sizing](https://tailwindcss.com/docs/preflight),
[CSS flex automatic minimum](https://www.w3.org/TR/css-flexbox-1/#min-size-auto),
[CSS intrinsic sizing](https://www.w3.org/TR/css-sizing-3/#intrinsic-sizes).

Use Android behavior and the existing parity fixtures as the starting inventory;
approved CSS alignment may deliberately change expectations on all three
platforms. Because the project is pre-release, update the specification, fixtures,
SDKs, and shared templates together. Do not introduce a permanent legacy solver
or a second authored layout mode to preserve incidental implementation behavior.
Future breaking changes after release will need explicit document versioning.

## Testing and observability built into the design

1. **Pure evaluation tests:** compare incremental results to uncached full
   evaluation, including fills, dynamic indexing, state removal, error timing,
   equal writes, resource limits, and failed/superseded candidates.
2. **Tree/diff tests:** replay random create/remove/reorder sequences into a
   reference tree; compare complete state and validate every operation's live
   handles, parentage, indices, and base revision. Test adversarial reorders.
3. **Layout tests:** deterministic fake metrics for exact geometry and complexity;
   browser CSS reference fixtures for supported layout semantics; real platform
   typography tests for wrapping, baselines, bidi, scale, emoji, and font loading.
   Browser/native font metrics need not be identical to establish layout policy.
4. **Animation tests:** fake clock, interruption preserving velocity, target vs
   presented geometry, sibling flow, exit/reenter, font/viewport changes, active
   work counts, cleanup, and reduced-motion transitions.
5. **Renderer conformance:** identical batches applied to DOM/UIKit/Views with
   focus/composition, accessibility, scrolling, native registration decoding,
   custom child ownership, teardown, and attachment recreation coverage.
6. **Complexity budgets:** track evaluation sites visited, nodes diffed, native
   views, measurement calls/misses, bridge calls/bytes, changed frames, active
   channels, allocation counts, and retained bytes. A leaf edit should not walk
   unrelated subtrees; actual layout dependencies may require ancestor/sibling work.
7. **End-to-end benchmarks:** retain gallery, Airbnb, Steam and platform-reference
   workloads; add deep wrapping trees, 10,000 keyed rows, large reorders,
   animated expansion during scrolling, and mixed native custom controls.

Expose these counters through a single debug snapshot, including reasons for
invalidation and phase timings. Keep the profiler optional and avoid hot-path
string formatting in release builds. Use meaningful output/work assertions,
not tests coupled to private cache implementations.

## Migration sequence and acceptance gates

| Phase | Deliverable | Gate before expanding scope |
| --- | --- | --- |
| 0. Characterization | Behavior ledger, counters, reproducible current baselines, Android frame trace, coordinated pre-release migration inventory | Distinguish supported CSS expectations, native policies, and actual defects; keep existing misses visible. |
| 1. Taffy/measurement spike | Same retained test trees through current layout and Taffy; managed-tree prototype; native text/custom-view and DOM probes | Compare semantics, warm/cold layout, deep-tree scaling, bridge traffic, Wasm size/startup and memory. Measure all three platforms; select tree API from evidence. |
| 2. Retained presentation tree | Generational handles, staged journals, dirty categories, typed resolved styles, headless mutation replayer | Abort leaves every committed index untouched; reorder preserves identity; unchanged branches avoid repeated discovery. |
| 3. Shared layout and platform application | Common measurement contract, shared special layouts, DOM then Android/UIKit batch application | Existing screens and approved CSS corrections pass; remove corresponding platform recursive geometry code and redundant caches. |
| 4. Incremental evaluation | Dependency subscriptions, retained instances/metadata, caller-scope fills | Full-evaluation oracle agrees; a local update does bounded unrelated work; diagnostics and resource policies remain correct. |
| 5. Shared animation lifecycle | Shared targets/presence/invalidation, active layout vs paint channels | True flow animation and retargeting pass on all platforms; no document evaluation/full-tree bridge per frame. |
| 6. View flattening and list indexing | Conservative materialization, height index, viewport/visibility paths | Demonstrated view/traversal reduction without IME, accessibility, clipping, focus, or scrolling regressions. |
| 7. Removal and release | Remove superseded reconcilers/caches, stabilize bindings, documentation and package tests | One production path, clean host APIs, performance and memory gates met. |

These are separable review units, not a requirement to ship a partially migrated
platform as supported. Use a host/test-only backend selector during migration;
the server must not select a renderer implementation. Keep the production legacy
path until a replacement is ready, then remove it instead of retaining two
indefinitely. This temporary development switch is not an authored compatibility
mode. Exact ordering of phases 3 and 4 can change after the spike; shared
identity and transaction correctness precede both.

Retain the current <50 ms simple/editor and <75 ms calendar warm browser p95
gates. Add CPU/work-count gates to detect regressions before they become visible.
An aspirational active-frame budget is <8 ms of Relo work at 60 Hz, with a tighter
device-specific budget at 120 Hz; validate on representative physical hardware.
Require bounded steady-state memory and report compressed payload/startup changes
against the current 375,983-byte Brotli Wasm baseline. Set an explicit size budget
after the spike; do not trade an unknown payload increase for an assumed speedup.

On Android, collect FrameTimeline/Perfetto evidence for UI, RenderThread, GPU,
and actual presentation. On iOS, use signposts and animation/hitch instruments
on a device. Add trusted input-to-visible-response runs rather than promoting
logical dispatch-to-layout proxies into touch-to-photon claims. Browser RAF
pacing alone does not certify compositor scrolling. Keep sparse Event Timing
results unmeasured and report reference controls alongside Relo controls.

## Decisions to carry into implementation

Adopt Taffy provisionally behind a small internal boundary, contingent on the
phase-1 comparison. Own Relo's retained tree, dependency/transaction semantics,
mutation protocol, and shared animation lifecycle. Preserve native rendering and
the Tailwind-style authoring surface. Align CSS semantics through a coordinated
pre-release migration. Keep UI-thread measurement initially. Leave full custom
drawing, mandatory workers, arbitrary new animation APIs, and lazy logical-list
semantics for separate, evidence-driven decisions.

The first implementation task should be the characterization and Taffy
measurement spike, not a wholesale renderer rewrite or another blanket cache.

## Audit reproducibility

The published sources inspected are downloaded under ignored
`artifacts/architecture-audit/` (`native-shell-tree-0.1.0`,
`native-shell-core-0.1.0`, `taffy-0.15.0`), including Cargo manifests and VCS
metadata. Relo file links above refer to the audited checkout. Existing benchmark
artifacts and limitations are recorded in the linked performance report.
No runtime code, dependency manifests, document behavior, or benchmark results
were changed by this audit.
