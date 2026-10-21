# Indexed web list geometry

`relo-presentation::viewport::HeightIndex` owns keyed row heights and a Fenwick
prefix-sum index. A structure change builds a new index atomically, retaining
measurements for surviving keys. Height edits, keyed offsets, first-visible-row
anchors and viewport boundaries take logarithmic work. Width changes explicitly
clear estimates. Queries do not traverse the logical document or serialize the
row collection.

The DOM adapter keeps its existing bounded 128-row window and overscan, native
scroll element, keyed editor ownership and eager logical validation. Visible rows
supply actual heights; the shared index supplies positions and scroll-anchor
correction. Corrections add only the content-position delta to the current native
offset, preserving wheel/momentum movement that occurs during layout. Ordinary
scroll containers use the same content-coordinate rule. Paint-only updates do
not snapshot or reset offsets. Removing a surface releases the Wasm owner. There is no per-scroll
set construction or full-row prefix scan.

UIKit keeps UICollectionView's indexed collection layout and Android keeps
RecyclerView/LinearLayoutManager. Replacing these native owners with a second
manual viewport controller would duplicate native momentum, accessibility,
recycling and self-sizing behavior. Shared row layout still uses Rust. The
portable index is available for future adapters without a native collection.

An independent linear oracle checks 10,000 mixed-height rows and many viewport
positions. Transaction tests cover invalid updates, zero heights, keyed reorders,
retirement and width resets. Browser list-anchor, prepend, variable-height,
virtualization and editor tests run with the rebuilt SDK in three browser engines.
Conservative physical view flattening and mount mutation application are complete;
materialized-parent offsets use the same identity journal. See the
[final migration report](shared-renderer-release.md).

The compiler marks only static layout wrappers around inert built-ins as potential
flattening candidates. It rejects dynamic classes/recipes, refs, semantics,
interaction, conditional controls, unknown components and component roots.
Constant theme records remain eligible. This proof is internal metadata and does
not expand the authored or canonical graph contract. The final mount planner
also protects surface, collection and native-containment boundaries.
