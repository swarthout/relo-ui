# Android baseline and migration decisions

Phase 1 establishes `fixtures/core-parity.json` as a common executable contract
for Rust and both native facades. It extracts positive/negative expressions, template
preflight and initial evaluated-input cases from `RuntimeTest` and section 17.
The reviewed built-in prop/event/command vocabulary now lives only in
`fixtures/builtin-contracts.json`, consumed by the Rust registry. The migration-only
native contract export and temporary Swift exception fields have been removed.
The corpus complements the existing state/lifecycle and renderer tests; those
tests remain acceptance gates when sessions migrate.

## Resolved baseline choices

| Difference | Baseline for the shared engine |
| --- | --- |
| Membership `in` and list `+` are implemented in both cores but absent from design section 7's EBNF | Preserve membership at comparison precedence and list concatenation with the existing 1,024-item limit; no document format change |
| `1 and true` erroneously returns true in Swift, while Android requires boolean operands | Require boolean operands in Rust; the temporary Swift exception has been retired |
| Non-whitespace CDATA | Both existing parsers reject it in the executable corpus; preserve that behavior |
| Flex container classes are allowed on Android Theme/Direction/Gesture/Split but not Swift | Preserve Android applicability for these structural native wrappers; both facades use that policy |
| Both runtimes use 64 queued/output events; design proposes larger starting bounds | Preserve the implemented 64-event limit initially; increasing limits requires its own measured change |
| Android numeric keys normalize via binary64, exact scalar strings distinguish canonically equivalent Unicode | Preserve type-sensitive finite numeric/string identity; never use Swift canonical String hashing for user record keys |
| Experimental roxmltree rejects namespaces; Android names/properties reject prefixed/namespace attributes during mount | Keep Relo's identifier-only names and unknown-attribute checks; do not create a namespace extension |
| Array indexing with a string reports `expressionError` in legacy Swift | Preserve Android `invalidArguments` in the shared engine |
| Kotlin and Swift report different parser wording/column offsets | Compare semantic results/error codes first; Rust emits UTF-8 offsets and one-based source positions, mapped by facades |

Native decoders, native service authorization, source spans after XML attribute
normalization, renderer editing/accessibility and host callbacks remain separate
test surfaces. A portable validation pass does not claim those checks ran.

## Acceptance inventory

The following inventory records the migration gates; current verification is in
[VERIFICATION.md](VERIFICATION.md). Native semantics/oracles are no longer retained.

Expressions/envelopes/XML/contracts/dependencies use the shared corpus and the
existing ten documents. Phase 3 must add transactional input/update tests and
scope/slot/key graph fixtures. Phase 4 must reproduce `RuntimeTest`'s draft/reset,
slots/events, model-before-handler, bad-render recovery, keyed reorder, show/if,
finally, busy/drop, latest and host binding tests, plus `AttachmentLifecycleTest`.
Phase 5 must run native renderer and example integration suites against the new
engine. Phase 6 must share flex/style/primitive arithmetic with native measurement
remaining outside Rust, compare RTL/wrapping/clamping outputs and benchmark the
crossing. No unimplemented gate is counted as passing merely because this
specification names it.
