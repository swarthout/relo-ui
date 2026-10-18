# Retained renderer release validation

The final migration makes retained Rust layout the production path for DOM,
UIKit and Android. XML, Tailwind-style classes, host registrations and native
controls remain the authoring and rendering interfaces. React remains optional.
The temporary comparison switches are removed.

## Ownership and changes

Rust owns dependency evaluation, immutable logical graphs, generational mount
journals, materialization eligibility, Taffy layout, changed frame delivery,
layout allocation overrides, presence/channel policy and spring sampling.
Platform adapters own native controls, intrinsic measurements, editing buffers,
accessibility, clocks, scrolling and paint resources. Native collection views
retain their collection indices; the web list uses the Rust height index.

The adapters consume the Rust journal to identify changed and retired routes.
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

Runtime regex is removed. Finite style tokens and SVG numbers use small parsers;
the test-only regex dependency checks numeric and named token equivalence.
Registration preflight traverses compiled expressions, including inactive branches,
models and handler writes. Literal text containing `host.name` no longer invents
a host-binding requirement. Constant bracket access discovers the same binding as
dot access. Browser releases use Rust's size profile and Binaryen's normal
instruction optimization; native release profiles are unchanged.

## Bundle comparison

Main baseline: `1801a06`, isolated checkout with its own installed workspace.
Both use the same pinned compiler, binding generator and Binaryen toolchain.

| Wasm bytes | Main | Retained renderer |
| --- | ---: | ---: |
| Raw | 1,338,085 | 1,229,139 |
| Gzip | 502,196 | 465,489 |
| Brotli | 375,983 | 359,232 |

All existing download ceilings pass without an increase. SDK ESM gzip grows from
61,677 to 65,800 bytes; Wasm plus SDK ESM gzip falls from 563,873 to 531,289 bytes.
ESM totals compress modules individually and are not a bundler's transfer estimate.
The playground emits compressed Wasm assets and its preview serves negotiated
compression. Plain static servers without compression transfer the raw asset.

Evidence: `artifacts/web/migration-baseline-size-report.log`,
`artifacts/web/retained-final-size-report.log`.

## Validation and performance

Final package/conformance checks and sequential interaction/scroll measurements
are in progress. Browser timing uses the existing trusted-input gallery, Airbnb,
Steam and browser-reference workloads. Diagnostics also record native measurement
callbacks, presentation bridge phases, physical versus logical nodes, and Wasm
linear memory. Native simulator/emulator markers remain dispatch-to-layout and
next-display-callback proxies; they do not certify physical touch-to-photon delay.

Record final revisions, artifacts, distributions and any unmet gates here before
marking phase 7 accepted.
