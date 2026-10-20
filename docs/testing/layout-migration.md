# Layout migration characterization

Implementation evidence: [Taffy and native measurement spike](taffy-spike.md).
The [retained presentation report](retained-presentation.md) records phase-2
transaction, identity and frame-delivery results.

## Implementation status

| Phase | Status |
| --- | --- |
| 0. Characterization | Counters and behavior ledger implemented; current performance misses retained. |
| 1. Taffy/measurement comparison | Rust, DOM, UIKit and Android text probes implemented; geometry and payload cost measured. Final full-screen measurements are in the release report; physical-device acceptance remains open. |
| 2. Retained presentation | Journaled identity/diff core, reference renderer and layout deltas implemented. |
| 3. Shared layout/platform application | Retained Rust frames are the production path on DOM, UIKit and Android. Target and presented caches remain separate; temporary selectors and recursive geometry paths are removed. |
| 4. Incremental evaluation | Retained source subscriptions, instances, metadata and immutable value contexts implemented; full-preparation and resource-cost oracles agree. See [report](incremental-evaluation.md). |
| 5. Shared animation lifecycle | Shared presence/channel policy and allocation/content boxes implemented across adapters. See [report](shared-animation-lifecycle.md); 17 UIKit, 12 Android and 39 browser lifecycle/layout checks passed. |
| 6. Flattening/list indexing | Shared web-list indexing, static materialization proof and physical hierarchy flattening implemented across all adapters. See [report](viewport-indexing.md). |
| 7. Removal/release | Production migration, flattening, old-path removal and local package/conformance validation complete. Final interaction, scrolling, startup, memory and bundle measurements retain known misses. See [release validation](shared-renderer-release.md); hosted CI and physical-device acceptance remain open. |

The [architecture audit](../design/rendering-architecture-audit.md) defines the
target. The project is pre-release: update shared templates, fixtures, and all
SDKs together when correcting semantics. A temporary test backend selector must
not become a server-selected renderer or permanent compatibility mode.

## Behavior ledger

| Area | Existing behavior | Migration policy and evidence needed |
| --- | --- | --- |
| Flex automatic minimum | Shared solver defaults minimum main size to zero | Follow CSS content-based automatic minimum and its scroll/overflow exceptions; verify existing `min-w-0`/`min-h-0` utilities and add browser reference cases. |
| Indefinite flex basis | `flex-1` parses to fixed zero; Android substitutes intrinsic size on an unbounded main axis | Resolve percentage basis centrally with definite/indefinite constraints; compare scrolling and nested flex fixtures. |
| Grid | Equal-width columns and maximum height per row | Lower this shorthand to tracks, then add grid track/span utilities. Preserve table accessibility independently. |
| Fractions and aspect ratio | Each renderer resolves proposals | One shared constraint model; compare percentage chains, min/max bounds, padding, and intrinsic images. |
| Utility conflicts | Source order plus recipe/invocation overrides | Document the deliberate authoring policy. A solver change must not accidentally change style precedence. |
| Text and baselines | Platform measurement with renderer-specific rounding | Keep native shaping; test constrained wrapping, bidi, fonts, scale, baselines, and device-pixel rounding. |
| Hit regions and native chrome | Platform minimum targets/control insets | Keep explicit native policies; distinguish hit geometry from authored visible size. |
| Editors | Native buffers, composition, model-before-handler ordering | Retain views and buffer ownership through keyed reorders and layout changes. |
| Flow animation | Animated allocation changes sibling layout | Keep target/presented geometry separate and test interruptions under a fake clock. |
| Scrolling and virtualization | Native scrolling; logical list rows expand eagerly | Keep native momentum and observer ordering; optimize windows/indexes without silently making logical validation lazy. |

The existing `fixtures/layout-parity.json` remains the authored baseline for the
current one-container solver. It is not proof of CSS conformance. Approved CSS
corrections need independent browser reference fixtures and explicit ledger entries.

## Counters and acceptance

`Stage.work` records visited elements, primitive/component reuse, charged logical
instances, and charged expression work. It belongs to the accepted stage and does
not alter the public graph or retained-value/resource accounting. Failed, aborted,
and superseded candidates do not publish these diagnostics. Cached work remains
charged even when actual visits fall.

Keep the existing [interaction/scroll baseline](interaction-performance.md),
including missed gates and sparse samples. The next comparison must report cold
and warm layout, leaf edits, constraint changes, measurement calls, bridge calls,
retained nodes/bytes, Wasm transfer size and startup. Use gallery, Airbnb, Steam,
deep wrapping trees, long lists and animation during scrolling. Geometry-only
microbenchmarks cannot establish input-to-paint or native scrolling acceptance.

Android gallery scrolling requires UI/RenderThread/GPU FrameTimeline evidence.
Run `scripts/android adb shell perfetto --help` on the target to inspect available
tracing support; save traces under `artifacts/android/performance/`. Native
simulator dispatch-to-layout and callback pacing are proxies, not physical input
presentation certification.

## Historical shared layout adapter checkpoint

This section records phase 3. The selectors and recursive production paths it
mentions have since been removed; current behavior and measurements are recorded
in the [release validation](shared-renderer-release.md).

At this checkpoint the temporary selectors were `RELO_SHARED_LAYOUT=1` for web builds and UIKit test
build settings, and Android instrumentation argument `reloSharedLayout=1`. These
are migration tools, not document or supported application settings.

Native leaf widgets supply intrinsic metrics synchronously on the UI executor.
Rust resolves container flow, equal grids, overlay, split allocation, scroll
content and viewport pages. Popups and virtualized rows own independent retained
layout scopes. Stable editors and native scrolling remain platform-owned.
Authored targets and active size/spacing overrides have independent layout caches;
an animation sample does not change the document revision. Geometry-only ticks
no longer clear all browser intrinsic measurements.

Local evidence at this checkpoint:

- Rust workspace formatting, strict Clippy and tests, including target/presented
  separation, hidden flow restoration, atomic invalid overrides and stale handles.
- UIKit: 36 contract/motion tests under the shared selector, including actual
  constrained expansion, scroll preservation, lifecycle reversal and stable editors.
- Android: 11 flex tests and 14 component/motion tests under the shared selector;
  RTL context changes and CSS text minimum sizes have explicit coverage.
- Browser: target/lifecycle and dedicated shared-layout cases run on Chromium,
  Firefox and WebKit. Reversal coverage retains one live editor and replaces the
  visible blended text snapshot when its destination changes.

Logs live under ignored `artifacts/{rust,ios,android,web}/shared-layout-*` paths.
These checks are correctness evidence, not new interaction or physical scrolling
latency measurements. Production defaults still use the established path until
migration acceptance. Padded zero-height allocation, shared lifecycle ownership,
incremental evaluation, list indexing, flattening and old-path removal remain
subsequent migration work.
