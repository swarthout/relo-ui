# Incremental evaluation and retained metadata

Implementation: `3a850db`, following `c5abc89` (phase 3). This report covers Rust
preparation and transport, not the remaining animation/renderer release gates.

Pure binding sites retain the fields and branches they actually execute. A
persistent subscription index selects affected sites from data/host field
changes and copy-on-write state-record changes. Actual projections distinguish
unrelated changes within the same record. Dirty instances propagate to their
ancestors; unchanged branches keep their graph nodes, target environments,
refs, busy ownership, native inputs and source locations.

The engine owns candidate instances and indexes. Prepare clones persistent map
roots; it never changes the committed subscription baseline. Retirement removes
exact owned keys, including conditional and keyed state. Abort, supersession and
failed validation discard the candidate. Scope metadata and native prop origins
are preserved, including caller-authored fills. `imbl` 7.0.2 supplies persistent
ordered maps/sets; Relo owns their transactional and language semantics.

Data is read from the accepted stage; host bindings have a separate live,
immutable owner. Cached event targets therefore read current accepted data after
an await, without carrying historical data records. Event payloads and handler
locals retain their existing snapshot semantics. A rejected data candidate never
becomes visible to a resumed handler.

State records share immutable JSON storage. Runtime writes and scoped edit guards
update the owning record's exact JSON cost. Graph nodes cache their own cost plus
child costs; changed native inputs and source records update their costs. The
independent oracle serializes the full public graph, native maps and states to
check that accounting. Cached work charges match full preparation; state
initializers are not re-executed or recharged when their scopes already exist.

Compiled sites have a direct AST lookup index. Source line/column positions are
indexed once rather than invoking roxmltree's source-scanning error-position
helper for every element and attribute. The position oracle checks Unicode,
CRLF and end-of-input behavior against roxmltree.

## Core benchmark

`scripts/rust preparation-bench 100` measures release-mode dispatch, preparation,
compact JSON encoding and commit. Each workload has 20 warmups and 100 samples.
The same example was copied into an isolated checkout of `c5abc89` for the
baseline. Cold time includes compilation and first preparation. Times are
milliseconds; each pair is **baseline / incremental**.

| Logical instances | Cold compile + prepare | Warm p95 | Actual element visits | Transport bytes |
| --- | --- | --- | --- | --- |
| 93 | 1.83 / 5.01 | 0.1647 / 0.0463 | 2 | 607 |
| 903 | 11.16 / 8.24 | 0.9243 / 0.0354 | 2 | 607 |
| 8,103 | 516.97 / 40.54 | 12.3445 / 0.0160 | 2 | 607 |

This synthetic tree puts many unchanged labels in one retained branch beside a
model-bound toggle. It demonstrates retained work and transport scaling, not
physical input-to-paint latency. The small-tree cold measurement regressed in
this run; the large-tree cold scan cost fell substantially. Do not infer a
browser/native speedup ratio from these microbenchmarks.

Logs: `artifacts/rust/{baseline,incremental}-final-preparation.{json,log}`. The
baseline checkout lives under ignored `artifacts/worktrees/preparation-baseline`.

## Correctness and remaining boundaries

Thirteen incremental oracles cover field/host changes, lazy branches, dynamic
indices, keyed reorder/remount, caller fills, rejected and superseded candidates,
ref conflicts, live data after awaits, exact retained costs and immutable state
snapshots. A local label edit beside 100 unrelated branches visits at most three
elements; a change to one field among 800 bindings selects one projection for
subscription checking. Full preparation produces the same public values and
logical resource charges.

The graph is immutable and indexed by logical identity; unchanged nodes share
`Arc` storage. Compact transport uses the retained committed index rather than
rebuilding an old-tree index. This does not yet replace each platform's native
view reconciler. Large changed collections can still visit their item routes;
viewport/list indexing is the next separate phase. Pure style/inherited-prop
changes can require traversing a component whose event environments change.

Browser tests rebuild SDK JavaScript and Wasm before running. The migration
caught a Firefox pagehide reentrancy error during measurement: layout owners now
defer invalidation and disposal until the active call returns. A deterministic
custom-view measurement test closes its surface inside the callback and checks
that disposal completes once without a Wasm aliasing error.

Production layout selectors, complete native mutation-batch application, shared
animation lifecycle, conservative flattening and release acceptance remain in
the migration sequence. No second production compatibility mode is intended.

## Validation

The rebuilt SDK and Wasm passed 144 Chromium, Firefox and WebKit cases, including
measurement-time teardown. UIKit passed 36 integration/motion cases with shared
layout; Android passed 31 flex, view, motion and component cases with shared
layout. The Python bridge passed the portable contract corpus. Logs are under
`artifacts/{web,ios,android,rust}/incremental-*`.

A further full-evaluation oracle covers signed-zero representation changes:
cache identity preserves JSON number bits even where expression equality treats
both zero signs equally. This protects exact wire costs and resource charges.

The phase-4 size gate remains failing: raw Wasm 2,328,538 bytes, gzip 801,686,
Brotli 552,218 (before the signed-zero fix). Removal of superseded paths and
release build tuning remain required; the existing budgets have not been raised.

The phase-4 size numbers above are a historical checkpoint. The final production
renderer, parser/export reductions and current transfer sizes are recorded in the
[release validation](shared-renderer-release.md).
