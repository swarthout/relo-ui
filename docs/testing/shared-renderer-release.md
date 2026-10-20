# Retained renderer release validation

The final migration makes retained Rust layout the production path for DOM,
UIKit and Android. XML, Tailwind-style classes, host registrations and native
controls remain the authoring and rendering interfaces. React remains optional.
The temporary comparison switches are removed.

## Ownership and changes

Rust owns dependency evaluation, immutable logical graphs, generational mount
journals, materialization eligibility, Taffy layout, changed frame delivery,
layout allocation overrides, presence/channel policy and spring sampling.
Adapters submit style sources, native insets and native minimum sizes with the
changed tree in one batch. Rust lowers utilities inside preparation and retains a
bounded class-parser cache; there is no per-node style-resolution round trip.
Production preparation returns only its token. Commit returns only created and
retired addresses; adapters already supplied the styles and structure. Full
replay batches remain inside Rust for reconciliation oracles instead of being
serialized twice and decoded by every host. Native measurement proposals and
metrics cross UniFFI as typed numeric records, preserving definite/min-content/
max-content constraints without a JSON round trip for every leaf callback.
Native tree descriptions also use typed records; only their open-ended primitive
props remain strict JSON. Browser JSON and native records enter the same staging,
style cache and validation path. Native motion requests sizes for its animated
widgets instead of receiving frame JSON for every changed descendant. A requested
size remains available after a settled layout emits an empty delta.

Premeasured natural metrics avoid repeated native calls for unbreakable,
explicitly single-line labels. Calendar labels declare their single-line intent;
wrapped text and custom views retain proposal-based native measurement. Insets,
font changes, hint replacement/removal and constraints remain part of invalidation.
The physical mount packet carries only addresses, materialization and changed/
retired routes; layout styles and content-counter replay commands stay in Rust.

Natural and presented layout retain independent animation caches. With no active
layout override, presented frames reuse a valid natural result; Taffy's pending
invalidations remain intact for the next animated solve. A fresh-layout oracle
checks transitions through content edits, constraint changes and overrides.
Native metric proposals share one bounded numeric store across both paths and
use short generational addresses across bridges. Failed measurements invalidate
both paths and cannot become a retry baseline.

Private route lookup indexes use hash maps to avoid repeated comparisons of long
common prefixes. Ordered state diffs and public metadata remain ordered, and mount
change lists are sorted explicitly. Compiled expressions share immutable ASTs and
cache their exact serialized charges; retained-value and evaluation-budget oracles
preserve existing accounting. Shared-value identity checks avoid walking the same
immutable theme dictionaries. Compact graph transport moves already-built child
JSON into parents instead of serializing descendants again at each ancestor.
Platform adapters own native controls, intrinsic measurements, editing buffers,
accessibility, clocks, scrolling and paint resources. Native collection views
retain their collection indices; the web list uses the Rust height index.
The DOM skips layout for paint-only focus/pressed changes and fixed-size values;
geometry, environment, viewport and synchronous host-size changes still request
layout. Layout-owned child-host resets are established before geometry is cached.

The adapters consume the Rust journal to identify changed and retired routes.
Their private layout keys are compact paths of committed logical generations;
aliases retain the mapping to authored routes. This avoids serializing long
document paths a second time and distinguishes replacement lifetimes. Reverse
identity maps retire caches even after a weak native widget reference expires.
Their accepted node indexes update along changed routes after commit and skip
reused subtrees. Failed custom decoders cannot install a candidate index. Reset
uses the existing compiled document and preserves native controls; replacement
installs a new document lifetime. Custom adapter events from disposed physical
instances cannot dispatch into a later incarnation with the same logical key.

Statically inert layout wrappers retain logical metadata but leave the physical
view hierarchy. Rust composes frames relative to the nearest materialized parent
and propagates flattened ancestor offsets even when a child's logical frame is
unchanged. Native adapters round absolute edges before subtracting parent origins.
Metadata view objects still exist, so fewer physical views does not imply fewer
allocated objects. Authored borders participate in border-box geometry; native
control chrome remains part of platform intrinsic measurement policy.

The recursive DOM/UIKit layout paths and Android flex traversal/cache are removed.
The standalone numeric flex APIs retained by native core packages are compatibility
utilities, not an alternative production renderer. The web prototype uses retained
presentation and the CSS conformance corpus instead of the old flex exports.

## Bounds and parser size

Public data retains depth 64 and existing byte limits. SDK-owned graph/layout JSON
uses a separate bounded depth of 512, allowing a valid nested layout tree to cross
an SDK bridge without relaxing public data decoding. Potential rendered depth is
bounded at 128 before evaluation, including component expansion and deepest-slot
fills; an evaluator check also covers retained subtrees. Logical keys use the
retained transport byte bound instead of the prototype's 4 KiB per-key ceiling.
Native description records enforce 128 levels, 10,000 described nodes and an
8 MiB transport budget before staging; committed subtree references retain the
tree's own logical-node accounting.

Runtime regex is removed. Finite style tokens and SVG numbers use small parsers;
the test-only regex dependency checks numeric and named token equivalence.
Registration preflight traverses compiled expressions, including inactive branches,
models and handler writes. Literal text containing `host.name` no longer invents
a host-binding requirement. Constant bracket access discovers the same binding as
dot access. Browser releases use Rust's size profile and Binaryen's normal
instruction optimization; native release profiles are unchanged. Browser-only
server validation, mocked verification and the obsolete per-node presentation-style
exports are removed. The shared behavior traces exercise the production browser
session API, including typed actions, model forwarding, finally blocks and outputs.

## Bundle comparison

Main baseline: `1801a06`, isolated checkout with its own installed workspace.
Both use the same pinned compiler, binding generator and Binaryen toolchain.

| Wasm bytes | Main | Retained renderer |
| --- | ---: | ---: |
| Raw | 1,338,085 | 1,376,952 |
| Gzip | 502,196 | 518,149 |
| Brotli | 375,983 | 391,693 |

All existing download ceilings pass without an increase. The final engine is
3.2% larger with gzip and 4.2% larger with Brotli than the optimized main baseline.
SDK ESM gzip grows from 61,677 to 65,543 bytes; combined Wasm plus SDK ESM gzip is
583,692 bytes versus 563,873. ESM totals compress modules individually and are
not a bundler's transfer estimate. The complete playground JavaScript, including
the SDK, is 70,285 gzip bytes; React is optional (1,720 additional ESM gzip bytes,
excluding React itself). The editor entry is 1,311 gzip bytes.

The playground emits compressed Wasm assets and its preview serves negotiated
compression. Plain static servers without compression transfer the raw asset.
Production HTTP tests check the sidecars, CSP, CORS, MIME and transfer lengths.

Evidence: `artifacts/web/migration-baseline-size-report.log`,
`artifacts/web/migration-final-sizes.log`.

## Validation and performance

Final package/conformance checks and sequential interaction/scroll measurements
are in progress. Browser timing uses the existing trusted-input gallery, Airbnb,
Steam and browser-reference workloads. Diagnostics also record native measurement
callbacks, presentation bridge phases, physical versus logical nodes, and Wasm
linear memory. Native simulator/emulator markers remain dispatch-to-layout and
next-display-callback proxies; they do not certify physical touch-to-photon delay.

Record final revisions, artifacts, distributions and any unmet gates here before
marking phase 7 accepted.
