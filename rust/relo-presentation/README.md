# Shared presentation engine

This internal crate owns platform-free presentation work. The current comparison
backend uses a retained Taffy tree with Relo-owned style and measurement records.
The live renderers still use the established layout path until end-to-end
comparison gates justify replacing it. See the
[migration ledger](../../docs/testing/layout-migration.md).

`LayoutTree::new` validates bounded structure and styles before retaining a tree.
`set_style` invalidates changed styles; `invalidate_intrinsic` reports changed
native text, fonts, images, or custom content. `compute` runs synchronously on the
caller's UI executor and does not retain the callback or platform views. Returned
frames are relative to the immediate layout parent, in logical units, without
pixel rounding. Available space distinguishes definite, min-content, and
max-content. The caller supplies resolved styles, including scoped direction.

Cached intrinsic results are valid only while content and environment stay the
same. On a font/locale/scale change call `invalidate_all_intrinsics`. Host probe
failures and invalid/nonfinite metrics invalidate computed caches before retry;
they never publish a successful snapshot. The existing document engine's
binary64 payload and resource contracts are independent of f32 layout geometry.

`compute_delta` delivers only changed rectangles. A warm request with unchanged
constraints performs no measurement or frame traversal and allocates no frame
snapshot. `compute` remains the explicit full-snapshot diagnostic path. This is
currently a synchronous local interface; the production bridge must tag frame
delivery with the committed revision and live node handles.

`RetainedTree` reconciles immutable resolved `Description` values into stable
generational handles. `prepare` returns an owned journal and proposed batch;
perform host decoding before `commit`, or drop it to abort. Newer attempts
supersede older ones, including on preparation failure. Candidates are branded
to their owner, so matching revision numbers cannot make a foreign candidate
committable. Aborted reservations never recycle the same generation.
The current internal description limits are 10,000 nodes, 128 levels, 4,096 UTF-8
bytes per logical key and 256 per kind. Check these against compiled document
identity budgets before enabling the backend for existing documents.

These presentation journals do not roll back earlier script assignments. The
runtime's segment-flush and effect/checkpoint rules remain authoritative; the
journal protects the committed render tree and its indexes.

Committed batches contain creates, property/style updates, changed child lists,
and bottom-up retirement. Revisions serialize as decimal strings, and payload
numbers remain ordinary JSON values. Keyed reorders preserve handles and native
buffer identity. `intrinsic_revision` is compiler/adapter metadata: change it
when content or environment affects measurement, and leave it stable for
fixed-geometry control values. It is not an authored document prop.
Use `prepare_replace` for explicit resets even if descriptions are identical.
When replacing the backend owner, assign a fresh attachment generation and close
old emitters. Recreated native views need full frame delivery and fresh intrinsic
measurements; `require_full_frames` resets just the delivery baseline.

`testing::ReferenceRenderer` validates live handles, parentage, attachment/revision
order and final reachability while replaying batches into a simple tree. It is a
headless test oracle; its full-state copying is deliberately not a production
renderer strategy. Native and DOM adapters are the next migration phase.

Styles support row/column flex layout, equal/fraction/fixed grid tracks and spans,
padding/borders, percentages, min/max sizing, aspect ratio, alignment, wrapping,
and direction. These internal records do not add document utilities by themselves.
Viewport roots must request a definite/full width explicitly; an automatic root
may size to its intrinsic content.

Run:

```sh
scripts/rust test
scripts/rust layout-bench 1000
scripts/rust tree-bench 1000
scripts/web layout-probe
RELO_LAYOUT_PROBE=1 scripts/web test layout-css.spec.ts layout-probe.spec.ts
scripts/android examples-test -Pandroid.testInstrumentationRunnerArguments.class=com.relo_ui.examples.LayoutProbeTest
scripts/ios examples-test -only-testing:ExamplesAppTests/LayoutProbeTests
```

Native checks require rebuilt Rust bindings/libraries: use `scripts/rust bindings`,
`scripts/android rust-build --release`, and `scripts/package-rust-apple`.
`probe_layout` is an internal UniFFI comparison endpoint with a local tree and no
locks around host measurement. The optional Wasm `presentation-probe` build is
served separately under ignored playground build assets. It does not replace
the default SDK Wasm asset.

The fixed-geometry microbenchmark validates identical geometry for a wide row
and wrapped calendar cells before timing. It includes neither platform shaping
nor existing native numeric caches. The layout benchmark reports full snapshots
and the unchanged delta path separately. The tree benchmark reports local edits
beside unchanged updates with 100, 1,000 and 9,000 static leaves.
It is not a substitute for gallery/Airbnb/Steam interaction or scroll acceptance.
