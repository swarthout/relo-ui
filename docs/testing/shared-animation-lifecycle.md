# Shared presence and animated allocation

Rust's `motion::lifecycle` owns mount/show/exit/reentry decisions, endpoint
eligibility, settings selection, reduced-motion snapping and interruption seeding.
DOM, UIKit and Android translate native appearance into numeric targets, then use
that policy with the existing allocation-free Rust sampler. Running reversals
retain the current sample and velocity; settled reentry can seed the enter
endpoint. Native frame clocks, widget paint, viewport visibility and bounded
snapshot resources remain adapter responsibilities.

The native channel ABI is mapped once at the DOM boundary. Lifecycle classes do
not enable ordinary property transitions. Width/height endpoints select only
those layout channels; paint-only transitions do not request layout. The shared
policy has deterministic tests independent of a display clock, complementing the
existing numerical sampler tests.

Presented layout has a flow-allocation box and an in-flow content box when size
channels are active. The content retains its padding/border minimum, native
identity, wrapping and baseline; the allocation can reach zero and continuously
move siblings. Dropping overrides restores the authored layout. Targets and their
intrinsic caches remain separate from presentation. DOM clips paint to the Rust
allocation where CSS border-box minimum insets would otherwise remain visible.
Native authored overflow clipping remains in effect. Absolute DOM child positions
account for the parent's border once.

Measurement uses one dynamic callback boundary, avoiding repeated monomorphized
copies of the container solver for every bridge/test closure. No measurement
callback or native object is retained in Rust.

Validation logs are `artifacts/rust/shared-lifecycle-verified-workspace.log`,
`artifacts/{web,ios,android}/shared-allocation-final*`. The final native checks
include padded collapse and retained-editor reversal, alongside existing text
wrapping/centering, retargeting, reduced-motion, lifecycle, scroll preservation
and text-snapshot tests. These are correctness checks, not physical frame-latency
certification. Production mount journals, physical flattening and old-path removal
are now complete; see the [final migration report](shared-renderer-release.md).
