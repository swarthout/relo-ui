# Shared layout and primitive policy

Rust owns flex geometry, utility-class policy, theme merging/recipe expansion and
canonical icon geometry. Native public APIs delegate to Rust by default. Color/font
lookup, path drawing and text/view measurement remain native renderer responsibilities.
The distributed SDK has no native flex arithmetic engine or runtime selector.
Swift/Kotlin geometry tests use the authored expected fixtures and measurement callbacks.

The flex engine preserves Android's freeze/reallocation, wrapping, min/max
constraints, weighted growth/shrink, spacing, cross sizing and axis reversal.
Ten authored fixtures cover empty/exact sizing, RTL/reverse-cross, overflowing gaps,
self alignment and wrapped/stretched lines. Native boundary tests verify one measurement per item at its resolved main size.
Invalid/nonfinite measurements and arithmetic overflow are rejected. The limit is
10,000 items per container, matching the document instance budget.

## Boundary and performance

`prepare_flex_layout` accepts typed UniFFI records and returns main sizes plus an
immutable retained plan. Native code measures views/text at these sizes, then calls
`SharedFlexPlan.finish` with one vector of cross sizes. This avoids JSON encoding,
JSON parsing and repeated main-axis allocation. There are two batched calls per
container; Rust never calls a native measurement callback or holds view handles.
Kotlin closes the continuation in a finally block; Swift releases it through ARC.
Style caches retain at most 64 values/512 KiB and return isolated values/copies.

A warmed 20-item Swift release microbenchmark on this arm64 Mac fell from 0.153 ms
with JSON to 0.019–0.021 ms with typed records (native oracle: 0.001 ms). The Kotlin JVM
boundary fell from 0.081 ms to 0.033–0.036 ms (native oracle: 0.020 ms). These are host
microbenchmarks, not physical-device frame budgets. The shrunk Android smoke app
also measures a real native surface while invalidating its full subtree and changing
width constraints: its API 36 arm64 emulator measurement improved from 0.322 ms
with JSON to 0.215 ms with typed records (earlier native baseline: 0.055 ms).
These measurements are separate warmed runs, not a statistical latency guarantee.
UIKit integration exercises wrapped text and native controls.

The default now uses shared geometry. New performance regressions should be fixed
in the shared engine or its boundary, rather than introducing another production
algorithm. Profile representative nested content on older supported physical phones
before a public release; this computer supplies simulator/emulator evidence only.

## Canonical implementation

Migration build configurations, native parser/evaluator/preparation/session sources,
and frozen policy oracles have been removed. Language-neutral fixtures and Rust
expected traces define the shared contract. Swift/Kotlin retain native lifecycle,
custom input decoding, scheduling, renderer measurement, public value conversion,
and presentation revisions used to skip unchanged native subtrees.
