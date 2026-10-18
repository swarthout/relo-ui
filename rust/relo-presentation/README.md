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

Styles support row/column flex layout, equal/fraction/fixed grid tracks and spans,
padding/borders, percentages, min/max sizing, aspect ratio, alignment, wrapping,
and direction. These internal records do not add document utilities by themselves.
Viewport roots must request a definite/full width explicitly; an automatic root
may size to its intrinsic content.

Run:

```sh
scripts/rust test
scripts/rust layout-bench 1000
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
nor existing native numeric caches. Warm Taffy currently gathers a full frame
snapshot even when nothing changes: the benchmark makes that overhead visible.
It is not a substitute for gallery/Airbnb/Steam interaction or scroll acceptance.
