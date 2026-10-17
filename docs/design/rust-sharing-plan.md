# Sharing Relo semantics with Rust and UniFFI

Status: migration decisions and implementation history; phases 0–6 are implemented.
See [the Rust guide](../../rust/README.md) for current setup and remaining release gates.
Date: 8 October 2026.

## Decisions and intended result

Use Rust for the portable document engine, UniFFI for internal Swift/Kotlin/Python
bindings, and a standalone Rust CLI for Unix workflows. Keep idiomatic public
Swift and Kotlin APIs and all native renderers. Application developers continue
to install ReloUI through Swift Package Manager/Maven and use normal native types;
they do not install Rust, invoke bindgen, manage FFI handles, or write capability
schemas. Shared-core maintainers own compilation and distribution.

The requirements clarified for this proposal are:

- Deliver a plan, install the local toolchain, and build a small validation proof
  of concept before beginning the production migration.
- Small, explicitly planned public API changes are acceptable; a wholesale API
  rewrite is unnecessary and would undermine the desired developer experience.
- Prioritize the Unix CLI and Python bindings. Other language bindings are future
  options rather than prerequisites.
- Server validation covers portable rules. Custom native input decoding remains
  on clients; there is no required generated application capability profile.
- Eventually share state, expression evaluation, and script execution too.

UniFFI has first-party Swift, Kotlin, Python, and Ruby generators; additional
languages use external generators with varying coverage. It generates language
bindings, while packaging and platform distribution remain our responsibility.
Pin the generator and runtime together rather than treating generated files as a
stable independent ABI. See the [UniFFI guide](https://mozilla.github.io/uniffi-rs/latest/)
and [release documentation](https://docs.rs/crate/uniffi/0.32.2).

## Existing implementation and migration constraints

The normative design is [technical design](native-ui-technical-design.md),
especially sections 3, 5–9, 16–17, 20, and 22. Android's implemented behavior and
tests remain the parity baseline; text in the proposal is not sufficient evidence
when implementation differs. Inventory differences and resolve them explicitly
before using Rust in production. This migration does not introduce a new document
format or change omitted `format` from its permanent v1 meaning.

| Current code | Behavior to account for |
| --- | --- |
| `android/relo-core/.../Document.kt`, `ios/Sources/ReloCore/Document.swift` | Strict envelopes, XML structure/definitions, source locations, and embedded language parsing |
| `android/relo-core/.../Language.kt`, `ios/Sources/ReloCore/Language.swift`, `JSONValue.swift` | Binary64 values, Unicode-scalar record identity/comparison, expression and script grammar, work budgets |
| `android/relo-core/.../Validation.kt`, `Contracts.kt`, `ios/Sources/ReloCore/Runtime.swift` | Built-in contracts, reachable dependencies, registration rules, native prop origin/decoding |
| Both `Session` implementations | State scopes, keys, reconciliation, model/event ordering, script tasks, attachment and replacement lifetimes |
| Both flex-layout and component-primitive implementations | Portable utility grammar, flex arithmetic, semantic control/selection behavior |
| `ios/Tools/ChatValidator/`, `backend/app/assistant/ui.py` | Headless session creation, mocked behavior traces, visible text/control/image assertions |

The current Python chat path bundles/repairs source and calls a Swift binary with
`{document, mocks, steps}` on stdin and an eight-second subprocess timeout. The
binary evaluates initial inputs and runs up to 40 interaction steps. Replacing
that binary with a syntax checker would reduce verification. Preserve this path
until a Rust headless runtime reproduces its observable behavior.

Keep the existing module responsibilities: Android `relo-core` remains free of
Android APIs, `relo-views` remains the renderer, Compose remains hosting, and
`relo-ui` remains convenience. On iOS, `ReloCore` remains UIKit-free, `ReloUIKit`
remains the sole renderer, and `ReloSwiftUI` remains hosting. Preserve iOS 16 and
Android minSdk 24/compileSdk 36/JDK 17/JVM target 11. Backend services and templates
remain shared under `backend/`; no platform-specific server copies.

## Proposed structure and ownership

```mermaid
flowchart TD
  Swift[Public ReloCore Swift facade] --> FFI[Internal generated UniFFI bindings]
  Kotlin[Public relo-core Kotlin facade] --> FFI
  Python[Python package] --> FFI
  FFI --> Core[Portable Rust engine]
  CLI[relo Unix CLI] --> Core
  Swift --> UIKit[ReloUIKit renderer and native services]
  Kotlin --> Views[Android View renderer and native services]
  Core --> Plan[Immutable plans, prepared graphs, diagnostics, effect requests]
```

The initial workspace is `rust/relo-core` (ordinary Rust logic), `rust/relo-ffi`
(UniFFI export layer), and `rust/relo-cli` (files/stdin/exit status). Keep UniFFI
out of the portable engine. As the implementation grows, split document/language,
runtime, and portable layout into internal crates only when their independent
testing/dependencies justify it; avoid a library for every source file.

| Component | Destination and rationale | Timing |
| --- | --- | --- |
| Strict JSON values/envelope decoding | Rust: one duplicate-key, finite-number, absent/null, Unicode-scalar and format policy | First production slice |
| XML parsing, definition/root normalization, spans | Rust: consistent grammar, source diagnostics and bounded parsing | First production slice |
| Expression/script AST and parsers | Rust: all definitions/handlers receive the same syntax checks, including unused definitions | First production slice |
| Built-in prop/event/command contracts and class grammar | Rust: one portable vocabulary and applicability policy | Validation phase |
| Template props/defaults/slots/events and dependency analysis | Rust: one shadowing, reachability and cycle policy | Validation phase |
| Expression evaluation and portable evaluated-input validation | Rust: same type rules, indexing, short circuiting, equality and budgets | Evaluation phase |
| State scopes, identity, reconciliation, model/event ordering | Rust: same graph and last-coherent-state behavior | Runtime phase |
| Script stepping, logical tasks, generations and event budgets | Rust engine, native executor adapters: same language semantics with host-owned asynchronous work | Runtime phase |
| Flex utility parsing and deterministic layout arithmetic | Rust after profiling/parity; native measurement callbacks and coordinate conversion remain native | Optional later slice |
| Portable selection/direction/theme metadata and icon geometry | Candidate Rust data/policy; benchmark crossings and preserve native accessibility/layout | Optional later slice |
| Codable/custom Swift decoders and Kotlin serializers | Native adapters: preserve ordinary host types, custom validation and unread-key checks | Stay native |
| Native views, text measurement, IME editing, focus, accessibility, virtualization and platform symbols | ReloUIKit/relo-views: these depend on native platform behavior | Stay native |
| Navigation, network/image loading, authentication, services and durable state | Host-owned; Rust can validate names/issue requests, but cannot decide authorization | Stay native/server-owned |
| Python template composition, AI repair policy, trusted URLs/catalog, persistence and HTTP caching | Shared Python backend: application policy is independent of portable SDK semantics | Stay in backend |

Input validation has three layers: Rust checks protocol/value/built-in rules;
native adapters decode custom inputs before any view update; host services enforce
business rules and authorization at invocation. Sharing portable checks does not
make a client validation result a substitute for server-side business validation.

## Boundary design and developer experience

Use an immutable Rust document-plan object behind existing `RemoteDocument`
facades. Swift's `JSONValue`/`JSONRecord` and Kotlin's `JsonElement` remain the
public value types. Preserve `ReloRuntime` registrations, native renderer APIs,
`RemoteSession`, error types, and the current `evaluateExpression` entry points
where feasible. Map structured Rust diagnostics into existing native errors.
Any necessary additive validation-report API should explain validation coverage;
callers must not equate a portable server pass with successful native mounting.

Export coarse operations: compile document, validate portable contracts, evaluate
expression, prepare update, commit/abort preparation, dispatch input/event,
complete effect, attach/detach, and close. Keep syntax trees and state internals
in Rust. Never call FFI for each token, prop lookup, layout pixel, or AST step.
The prototype takes UTF-8 strings and returns records; benchmark that simple
representation before introducing more complex FFI value models.

Production value transport must retain absent versus null, literal versus bound
origin, finite binary64 semantics, Unicode-scalar key identity, and source spans.
In particular, a Swift `[String: Value]` can collapse canonically equivalent keys;
reuse `JSONRecord` and encode exact UTF-8 or transport records as ordered key/value
entries. Do not map arbitrary user records directly to a generated Swift dictionary.
Keep duplicate keys invalid; do not add permissive coercion or numeric rules from
serde by accident. Preserve native-only decoded objects in an adapter registry
keyed by opaque logical IDs; they must never enter Rust values or wire JSON.

Stage updates as transactions. Rust produces a candidate graph and decoded-input
requests carrying value/origin/source context. The native adapter decodes **all**
affected custom props before commit. If any decoder rejects them, discard the
candidate and retain the old state, data, graph, and views. Replacements count
both old/candidate resources toward budgets. Adapter decoding must not introduce
partial native updates. Native callbacks follow the existing scheduling/reentrancy
rules rather than firing while Rust is mutating a session.

Compilation/portable validation may run off the UI thread. Stateful session entry
points stay serialized by the existing MainActor/Android dispatcher facade.
UniFFI object thread-safety requirements do not confer arbitrary concurrent
session semantics: use a narrow synchronized engine if needed, and never hold its
lock while decoding native inputs, calling a host service, or applying graph patches.

Model scripts as a resumable engine. A call yields an effect request with an
invocation ID, owning scope, payload, generation and deadline; a native executor
runs the registered closure/suspend function and later returns a completion.
Keep `.latest`, busy tracking, cancellation, stale-result rejection, shared chain
budgets, and lifecycle invalidation in Rust. Swift/Kotlin own their task scheduling
and native service handles. No executor blocks the main thread and Rust does not
embed a second mobile UI event loop. Verify this design with one asynchronous
handler before porting the whole session. Add a Rust executor only if direct
UniFFI async calls prove necessary and satisfy the same lifecycle tests.

## Server interfaces and validation coverage

Offer a single engine through CLI and Python. Suggested production commands:

```sh
relo validate document.json
cat document.json | relo validate -
relo validate --xml screen.xml
relo verify chat-request.json
relo validate --json-lines < documents.ndjson
```

The `relo` executable implements these interfaces under `rust/`. The older
`relo-validate` retains its explicitly structural-only report for POC consumers.

Use UTF-8 files/stdin, machine-readable reports on stdout, diagnostics/logs on
stderr, and documented exit codes. Add optional human-readable output and NDJSON
batching later; each NDJSON record is independent, bounded, and correlatable.
Validation must not fetch files/URLs referenced by a document. Distinguish invalid
documents, operational failures and incomplete coverage in the report. In strict
production modes, required checks that cannot run must fail rather than silently
claiming full validation.

A production report should identify checks performed, diagnostics, requirements
discovered, checks deferred to clients, and core/protocol version. Portable mode
checks the entire grammar and built-in/template contracts; it discovers custom
component/action/ref/navigation dependencies but leaves their availability and
custom payload decoding to the mounted client. Unknown native names are explicit
deferred requirements, not silently supported components. Clients always run
registration-aware preflight and evaluated-input decoding against live registrations,
including inactive-branch name checks. Theme/route support that requires a host is
also deferred. No application must author a separate capabilities manifest.

Headless `verify` adds graph expansion and mocked effects, matching the existing
chat request/response semantics. Keep assistant capability names and Map input
validation in host/backend policy; test data supplied to a verifier does not
authorize real services. A content-sized subtree/trusted-image rule remains Python
AI policy, not a universal Relo contract. An in-process Python binding removes
subprocess overhead but loses process isolation; retain the CLI for untrusted
inputs and external wall-clock/memory supervision. Interpreter work limits do not
alone bound native host service work. Benchmark before changing the current chat
deployment default or its eight-second timeout.

## Packaging, versions and tools

For iOS, compile static Rust libraries for arm64 devices and arm64/x86_64
simulators, combine simulator architectures, and create an XCFramework containing
the C headers/module map. Publish the binary as an internal SwiftPM binary target
with generated Swift sources behind `ReloCore`. Keep generated ownership and
cleanup invisible to application code. Build a separate macOS binary/library for
server tooling and host tests. [Rust's Apple target documentation](https://doc.rust-lang.org/rustc/platform-support/apple-ios.html)
describes the required SDKs and deployment-target variable.

For Android, ship the compiled `.so` files in a private companion AAR for
arm64-v8a, armeabi-v7a, x86_64 and x86, paired with the generated Kotlin code and
the supported JNA dependency. Keep the public `relo-core` facade platform-free;
connect it transitively through `relo-views`/convenience dependencies and provide
host-native artifacts for JVM-only consumers/tests. Validate the exact dependency
graph and native loading before adopting this split, so current integrations need
no additional dependency declarations. Configure Android-specific UniFFI cleaner
behavior appropriately; the prototype's JVM bindings are not packaged mobile code.
Test native loading under minSdk 24, shrinking/R8, release builds, all advertised
ABIs, and required native page alignment. [cargo-ndk](https://github.com/bbqsrc/cargo-ndk)
supports producing the Android `jniLibs` directory layout; SDK ownership stays in
the existing scripts.

For Python, publish platform wheels pairing generated Python and its dynamic
library; users should `pip install` without Rust. Start with Linux x86_64/arm64
and macOS arm64 (other platforms only when promised). Define the oldest supported
Linux libc/container baseline and build/test there. Build CLI archives on their
actual target platforms; adding a Rust target on macOS does not provide a Linux
linker or prove Linux runtime compatibility. Use the CLI to support other server
languages immediately. Third-party UniFFI generators or a separate maintained C
ABI can be added for concrete demand; neither is a free portability guarantee.

Release native binaries, generated bindings, facade packages, and CLI/Python
artifacts from one core revision. Keep UniFFI library checksum verification
enabled, pin generator/runtime versions, and test intentional mismatches.
Artifact versions, protocol format, and document representation/cache identities
remain separate. Include checksums, source/revision metadata and dependency-license
inventory in releases. Do not expose raw UniFFI symbols as a supported public ABI.

The local installation uses rustup, with Rust 1.99.0/rustfmt/Clippy pinned under
`rust/`, UniFFI 0.32.2 pinned in Cargo, and cargo-ndk 4.1.2. Seven mobile standard
library targets and NDK 28.2.13676358 are installed. The existing Xcode and workspace
Android SDK/JDK are reused. See [rust/README.md](../../rust/README.md) for reproducible
setup and test commands and the [rustup installation guide](https://rust-lang.github.io/rustup/installation/index.html)
for the upstream installation mechanism. No SDKs/caches/binaries enter version control.

## Phased implementation and completion gates

| Phase | Deliverable | Gate before moving on |
| --- | --- | --- |
| 0: foundation and proof of concept | Pinned tools/workspace; envelope/XML structural checks; CLI plus generated bindings | Same corpus passes Rust/CLI/Python/Swift/Kotlin; all mobile targets cross-compile; coverage explicitly incomplete |
| 1: parity specification | Extract Android unit tests and section 17 scenarios into shared positive/negative fixtures; record Swift differences | Documented decisions for every discrepancy; existing Android behavior preserved unless a protocol change is explicitly accepted |
| 2: complete portable validation | Strict values, full XML/language parsing, spans, contracts, templates/dependency discovery and reports | Invalid handlers in unused definitions rejected; missing custom checks reported; existing mobile/session validator acceptance corpus matches |
| 3: evaluation and staged preparation | Shared evaluator, initial expansion, built-in evaluated input checks; two-stage native decoding | Number/Unicode/type/budget parity; no state/view changes after any preparation failure; off-main compilation proven |
| 4: logical runtime and headless verifier | State/identity/reconciliation, resumable scripts, mock executor, chat behavior contract | Latest/busy/model/slots/keys/close/detach/replace tests pass; existing chat verifier trace parity; no late writes or duplicate callbacks |
| 5: mobile facade migration and server adoption | Prebuilt XCFramework/AAR/wheels/CLI, mobile facades switched internally, Python chooses CLI/binding | Existing examples compile; UIKit/View integration tests pass; API diff reviewed; users need no Rust; Linux CLI/Python package tested |
| 6: optional arithmetic/policy sharing | Flex calculation and primitive policy that benchmarks justify | Cross-platform geometry/RTL/measurement fixtures and older-device profiling prove correctness and acceptable crossing overhead |

Phases 2–4 can ship useful server tooling before production mobile switching,
but adapters cannot replace their core until the full behavior they depend on is
implemented. During migration retain an internal build/test selection of legacy
and Rust engines. Run both against snapshots in CI; never execute live actions
twice. Roll back by selecting a complete tested SDK/backend artifact, not by
mixing an old native library with new generated bindings. Remove duplicate legacy
semantics only after all gates pass; indefinite parallel implementations defeat
the consistency objective.

Do not estimate a calendar from the prototype: whole-session migration, custom
decoder staging, and prebuilt package distribution are the substantial work.
Phase 1 should produce estimates from the actual parity gaps and measured FFI costs.

## Verification strategy and current limits

Shared fixtures should describe input, registrations/mocks where applicable,
expected normalized plans/graphs/diagnostics and event/effect traces. Run them
directly in Rust and through every supported binding/CLI; compare semantic error
codes/spans rather than platform parser wording. Add numeric boundaries, Unicode
normalization distinctions, key ordering, literal-origin coercion, XML attribute
normalization, grammar blocks, inactive branches, reachability and cycle cases.
Fuzz JSON/XML/language parsing and bounded expansion; test depth/bytes/steps/events/
instances/invocations/retained-value/time limits on all mutations, including retries
and replacements. Source spans need an agreed UTF-8 offset plus line/column policy.

Keep actual renderer tests native: editing/IME, focus/accessibility, scrolling,
virtualization, keyboard/state preservation and navigation cannot be proven by a
headless graph or screenshot. Measure native package size, cold/warm mount and
update latency, FFI serialization/allocations, and retained memory against legacy
cores on a representative older supported device. Establish thresholds from that
baseline before selecting architecture-specific optimizations.

Phases 0–4 now implement portable syntax, evaluated built-ins, staged graphs and
mocked behavior execution. Production native facade/package/backend switching
remains phase 5 work. Custom inputs remain client checks; live host values are
explicitly deferred by portable validation. See [rust/VERIFICATION.md](../../rust/VERIFICATION.md)
and [rust/PHASES.md](../../rust/PHASES.md) for the checked scope and review stack.
Packaging and real device execution remain phase 5 gates; phase 6 is authorized
as part of this implementation, including its geometry and profiling checks.


### Phase 5 implementation

Native facades now delegate document compilation, evaluation, preparation and
logical runtime to Rust. Native adapters stage custom decoding and execute yielded
host work outside FFI locks. Backend CLI/Python selection and prebuilt SDK/wheel
packaging are implemented. See [distribution instructions](../../rust/DISTRIBUTION.md)
and [verification evidence](../../rust/VERIFICATION.md) for actual gates and remaining
release/device coverage. Phase 6 proceeds with arithmetic fixtures and measured
FFI costs; older physical-device profiling cannot be inferred from simulators.


### Phase 6 implementation and adoption decision

Utility parsing, public theme/recipe policy, icon geometry and flex arithmetic now
use Rust by default. JSON layout conversion was replaced with typed batched UniFFI
records and a retained plan, reducing measured crossing costs. Native flex arithmetic
was removed from production and moved to test-only parity oracles. Native measurement
and renderer ownership stay on each platform. [LAYOUT.md](../../rust/LAYOUT.md) records
the boundary, measurements and the explicit retirement of migration-only legacy
sources after review. Future fixes belong in one shared implementation.
