# Retained presentation tree and frame delivery

Date: 18 October 2026. Measured source: `a490551`, following the
[Taffy comparison](taffy-spike.md). This implements the phase-2 core, not live
DOM/UIKit/Android renderer adoption.

## Identity and transactions

`RetainedTree` reconciles immutable resolved descriptions into generational
handles. Keyed reorders preserve handles; kind changes and explicit resets
recreate them. Preparation produces a journal without changing committed nodes,
parentage or indexes. Dropping, superseding or rejecting a candidate preserves
the committed tree. Candidates are tied to their owner, not just their revision.

The output contains creates, property/style patches, changed child lists and
bottom-up retirements. Removed properties are distinct from properties set to
null. Attachment generations reject obsolete renderers; decimal-string revisions
avoid loss of precision in JavaScript. A retained handle rejects late events
after its slot is recycled. These journals preserve presentation state; they do
not change the runtime's existing script segment/effect checkpoint semantics.

The headless reference renderer replays complete batches and validates revision,
parentage, reachability and handle lifetime. Tests include 500 deterministic
adversarial edit/reorder/delete sequences, failed and foreign candidates,
explicit identical-input resets, native identity reuse and control-value edits
that do not invalidate geometry.

## Layout delivery

`LayoutTree::compute_delta` avoids measurement, frame traversal and snapshot
allocation for unchanged constraints and content. Changed requests return only
changed rectangles. `compute` remains a full-snapshot diagnostic interface.
Recreated views can request all frames again without discarding valid layout
math; replacing native widgets also requires intrinsic invalidation.

Baseline tests now cover padded and fixed-size text and alignment changes. A
native baseline may exceed a clipped text box's height. Baseline demand changes
invalidate cached leaves, including leaves whose explicit dimensions otherwise
allow layout to skip measurement.

## Microbenchmarks

Apple M4, release Rust, 1,000 samples per warm distribution, native simulators and
emulators stopped, builds idle. Times below exclude document evaluation, host
decoding, platform rendering and presentation. Description construction and JSON
encoding are outside the timed tree section. Cold tree timings are single
observations, not latency distributions.

| Retained nodes | Cold prepare + commit µs | Local edit p95 µs | Unchanged p95 µs | Local edit visits / operations |
| --- | ---: | ---: | ---: | ---: |
| 103 | 190.250 | 1.792 | 0.125 | 3 / 1 |
| 1,003 | 1,104.209 | 1.750 | 0.125 | 3 / 1 |
| 9,003 | 7,931.958 | 1.292 | 0.084 | 3 / 1 |

The immutable static branch is shared across updates. This demonstrates skipping
unrelated retained work, not arbitrary large-tree edits at constant cost. The
local-edit JSON batch was 406–407 bytes, excluding transport framing. An unchanged
update visits one root and emits no operations, while still advancing the
revision barrier.

| Layout workload | Nodes | Retained full snapshot p95 µs | Unchanged delta p95 µs | Warm measurements / frame visits |
| --- | ---: | ---: | ---: | ---: |
| Wide row | 201 | 3.333 | 0.042 | 0 / 0 |
| Calendar cells | 43 | 0.417 | 0.042 | 0 / 0 |

The full snapshot now copies cached frames without rediscovering them. The delta
path does neither. The approximately 42 ns observations approach the host timer's
resolution; work counts are the stronger evidence. Changed layout still collects
frames across the layout tree. Cold Taffy construction remains additional work;
no end-to-end input or scrolling speedup is claimed.

## Phase-2 validation and integration checkpoint

This section records the phase-2 checkpoint. Its integration work is now complete;
current ownership, limits and performance are in the [release report](shared-renderer-release.md).

- `scripts/rust test`: formatting, strict workspace Clippy and workspace tests
  passed, including 21 presentation tests.
- `scripts/rust python-test`: 43 CLI/UniFFI parity cases, clean versus acknowledged
  graph effects, native measurement callback and shared layout corpora passed.
- Web type checking and formatting passed; 15 focused CSS/Wasm measurement tests
  passed in Chromium, Firefox and WebKit, including empty delta and frame recovery.

The Python smoke test previously assumed a graph checkpoint before every effect.
It now tests the existing distinction: a clean effect offers no candidate; a
state-changing effect waits for candidate acknowledgement before delivery. This
does not change effect ordering in the runtime.

The next phase must connect committed handles and revisions to retained layout,
lower resolved document styles, and apply batches through platform adapters.
Scroll/Popup/Split/List behavior, native controls, custom registration, editor
composition and animation require integration coverage before replacing a live
renderer. Full-screen gallery/Airbnb/Steam and physical-device acceptance remain
open. The prototype identity limits must also be reconciled with compiled
document budgets before enabling it for existing documents.

Reproduce with:

```sh
scripts/rust tree-bench 1000
scripts/rust layout-bench 1000
scripts/rust test
scripts/rust python-test
scripts/web layout-probe
RELO_LAYOUT_PROBE=1 scripts/web test layout-css.spec.ts layout-probe.spec.ts
```

Ignored evidence: `artifacts/rust/retained-tree-benchmark.json`,
`retained-layout-benchmark.json`, `retained-tree-final-workspace.log`,
`retained-tree-final-python.log`, and `artifacts/web/retained-delta-tests.log`.
