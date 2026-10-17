# ReloUI web platform implementation plan

Status: implementation delivered as phases 0–5 in stacked PRs. The APIs below
record the approved design; executable APIs/examples are in `web/`. Automated
coverage and outstanding manual release gates are tracked in
[the coverage ledger](../testing/web-parity-matrix.md) and
[release checks](../testing/web-release.md).
Date: 16 October 2026.

## 1. Product scope and agreed requirements

Build a reusable browser SDK and use it for live documentation examples and an
XML/data playground. Deliver platform parity in stages. Provide a TypeScript/DOM
API and an optional React integration in the first release. React must feel
natural to SPA developers without becoming a dependency of the base SDK.

Preserve the native integration model: documents compose Relo primitives and
registered host components; typed actions call application services; bindings
connect host state; the application owns routing and backend access. Define
runtime validators once and infer TypeScript types from them, with no required
code generation. The initial playground edits XML/data and uses bundled host
capabilities; it does not execute user-authored JavaScript or React.

The docs website's framework, visual design, hosting and deployment are separate
decisions. This work supplies embeddable examples and a playground application
that can be integrated into that eventual site.

## 2. Architecture and repository structure

Reuse `rust/relo-core` and its motion implementation. Add a `relo-wasm` export
crate instead of adapting the mobile UniFFI wrapper to JavaScript. Keep public
TypeScript APIs separate from generated bindings and engine handles.

| Layer | Responsibility |
| --- | --- |
| `rust/relo-core` | Existing document/language validation, evaluation, state, identity, graph preparation, script scheduling, layout/style/theme/icon policy and motion sampling |
| `rust/relo-wasm` | Internal Wasm exports, explicit resource disposal, coarse operation/value transport and structured diagnostics |
| Web core facade | Documents, registrations, typed decoding, sessions, host bindings, serialized turns and asynchronous effect execution |
| DOM renderer | DOM identity, native HTML controls, measurement, layout application, editing, accessibility, images, scrolling, presentation and frame scheduling |
| Web convenience entry point | Normal `ReloUI` setup and mounting |
| React integration | Session ownership hooks, a DOM surface host and registered React component adapters |
| Web Components support package | Browser implementations of the services and adapters needed by the existing copied XML component library |

Proposed layout:

```text
rust/relo-wasm/
web/
  packages/web/src/{core,dom}/
  packages/react/
  packages/components/
  examples/                  # DOM and React consumer applications
  playground/                # editor shell and isolated preview
  tests/
scripts/web
docs/testing/web-parity-matrix.md
```

Start with three npm packages: `@relo-ui/web`, `@relo-ui/react` and
`@relo-ui/components` (names subject to availability). The web package exposes
`/core` and `/dom` subpaths as well as the convenience entry point. This keeps
internal boundaries equivalent to native without requiring several tiny packages.
Core imports must not touch `window` or `document`. React and React DOM are peer
dependencies of the React package only. Generated Wasm/glue lives in ignored build
output and is included in the published web package.

Android behavior and tests remain the parity baseline. Preserve the format-1
envelope, XML names, expression/script language, `model`, slots, refs, keys, class
grammar and failure behavior. Templates and backend services remain shared; do
not create web-specific copies under another backend directory.

## 3. Wasm integration and portability

Use `wasm-bindgen` with `wasm32-unknown-unknown`. Prefer its `web` output and an
explicit async loader so ordinary ES modules and bundlers use the same runtime.
The generated `web` output supports direct browser loading; bundler output has
different integration assumptions. Verify the chosen packaging in real consumer
apps rather than assuming every bundler handles Wasm imports identically.
[Deployment reference](https://wasm-bindgen.github.io/wasm-bindgen/reference/deployment.html).

Expose internal operations equivalent to the existing session bridge: compile,
snapshot, prepare data/replacement, commit, abort, dispatch, complete effect,
timeout, attach, detach and close. Expose batched layout preparation/finish and
motion sampling. Keep ASTs, interpreter execution and state in Rust. Do not
export a generic arbitrary engine mutation interface to applications.

Important portability work is already visible in the repository:

- `language.rs` uses `Instant` for active evaluation budgets; `runtime.rs` uses it
  for effect deadlines. Introduce a monotonic clock abstraction or a narrowly
  scoped browser-compatible clock implementation. Preserve work limits, active
  execution timing, pause/resume behavior and the current action timeout. Test
  delayed completions when a background tab delays its timer callback. The bare
  Wasm target does not supply all operating-system facilities;
  [Rust target documentation](https://doc.rust-lang.org/stable/rustc/platform-support/wasm32-unknown-unknown.html).
- Build only the Wasm dependency graph; do not pull UniFFI, JNI, native library
  packaging or CLI filesystem dependencies into the browser target. Check the
  motion exports for target-specific dependencies as part of the spike.
- Keep internal `u64` tokens lossless across the JS boundary, using opaque strings
  or `bigint` internally rather than JS numbers. Public document numbers retain
  the existing finite binary64 semantics.

Start with bounded UTF-8 JSON transport for whole session turns, then measure it.
Use typed arrays for layout and motion batches where crossing/serialization cost
matters. Preserve literal/bound origin, absent/null, exact record keys and source
locations. Decode network envelope text in Rust before any `JSON.parse` can erase
duplicate keys. Validate JS object inputs before serialization: reject undefined,
nonfinite numbers, bigint, cycles, unsupported objects and ill-formed Unicode
instead of silently changing them through `JSON.stringify`. Use safe own-property
record handling, including keys such as `__proto__`.

Load/cache the engine once per JS realm and isolate each session's resources.
`ReloUI.create()` owns initialization; accept an optional Wasm URL/loader for
asset pipelines and restrictive hosting. Serve a version-matched `.wasm` asset
with `application/wasm`; include a non-streaming initialization path and actionable
load/CSP errors. The MIME requirement is documented by
[MDN](https://developer.mozilla.org/en-US/docs/WebAssembly/Reference/JavaScript_interface/instantiateStreaming_static).
Consumers install npm artifacts and do not need a Rust toolchain.

Use a single-threaded engine on the preview's main thread initially. Keep DOM
decoding and synchronous controlled events in the same serialized turn. A worker
can later run editor diagnostics on a separate immutable compilation; moving the
live session into a worker requires an explicit ordering/latency design. Do not
introduce threading or cross-origin isolation as prerequisites.

## 4. Framework-independent application API

Retain `ReloUI`, `RemoteDocument`, `RemoteSession` and `HostBinding` names. Make
loading asynchronous and normal session operations synchronous after loading.
The following example runs without React:

```ts
import { ReloUI, RemoteDocument } from '@relo-ui/web';

const runtime = await ReloUI.create();
const remoteDocument = RemoteDocument.create({
  data: { name: 'Scott' },
  source: `
    <Column state="{count:0}" class="p-4 gap-3">
      <Text bind-text="data.name" />
      <Text bind-text="count == 0 ? 'No clicks yet' : 'Clicked'" />
      <Button title="Increment" on-press="set count to count + 1" />
    </Column>
  `,
});

const session = runtime.session(remoteDocument);
const surface = runtime.mount(document.getElementById('demo')!, {
  session,
  sizing: 'content', // or 'viewport' in an explicitly sized container
});
session.onError(error => showError(error)); // returns an unsubscribe function

// A host snapshot update preserves compatible local component state.
session.updateData({ name: 'Sam' });

// Explicit document replacement resets local state, tasks and motion history.
session.replace(nextDocument);

// On final route/application disposal:
surface.detach();
session.close();
```

The page supplies `#demo`; `nextDocument` and `showError` are application values.
Define `updateData` as replacing the data record, matching native behavior; name a
future partial merge differently. `replace` is transactional: failure preserves
the previous document/graph. Registrations snapshot at session creation. Reject a
second simultaneous surface attachment. Detach releases the renderer and its
callbacks while retaining the logical session; closing cancels work, releases
bindings and frees Wasm resources. Both disposal methods are idempotent.

The facade must follow the current native session adapter's turn protocol:
serialize entry points; decode all candidate custom inputs; commit the candidate
token; publish its graph; process continuation candidates before running external
effects. On decode failure, abort and process the returned continuation/errors.
Preserve already accepted script state while retaining the last coherent graph;
external data updates and explicit replacements remain transactional. Execute
each effect once, schedule its advertised deadline, and invalidate cancelled IDs.
Defer reentrant callbacks until the current turn is coherent. In particular,
controlled model assignment and synchronous change forwarding must finish before
the next user event; do not defer this work to React effects or animation frames.

## 5. Typed services, backend APIs, bindings and routing

Accept Standard Schema-compatible validators for action inputs/outputs and
bindings. Use Zod in examples because developers can infer types directly from
its validators; do not make Zod a base-SDK runtime dependency. TypeScript type
annotations alone cannot validate downloaded documents because they are erased.
[TypeScript](https://www.typescriptlang.org/docs/handbook/2/basic-types),
[Standard Schema](https://standardschema.dev/schema), [Zod](https://zod.dev/basics).

```ts
import { z } from 'zod';
import { ActionError, HostBinding, RemoteDocument } from '@relo-ui/web';

const SaveDraft = z.strictObject({ name: z.string().min(1) });
const SavedAccount = z.strictObject({ id: z.string(), name: z.string() });

runtime.action('account.save', {
  input: SaveDraft,
  output: SavedAccount,
}, async (draft, { signal }) => {
  // draft is inferred; this can also call an existing generated API client.
  const response = await fetch('/api/account', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(draft),
    signal,
  });
  if (!response.ok) throw new ActionError('unavailable', 'Unable to save.');
  return response.json(); // SDK validates the result before resuming XML.
});

const favorites = new HostBinding({
  schema: z.array(z.string()),
  initial: [],
  set: value => favoritesStore.set(value),
});
runtime.binding('favorites', favorites);
const unsubscribe = favoritesStore.subscribe(value => favorites.update(value));
// Call unsubscribe when the host binding's application owner is disposed.

runtime.navigation = {
  supports: route => route === 'account-detail',
  open: ({ route, payload, presentation }, { signal }) =>
    appRouter.open(route, payload, { presentation, signal }),
  close: ({ signal }) => appRouter.close({ signal }),
};

// Register everything before creating sessions.
const response = await fetch('/screens/settings', { signal: routeSignal });
if (!response.ok) throw new Error('Unable to load settings');
const remoteDocument = RemoteDocument.decode(await response.text());
const session = runtime.session(remoteDocument);
```

The store, router and route signal are host-owned values. An action is an ordinary
async function with an `AbortSignal`,
not an automatic HTTP endpoint. Hosts keep authentication, API clients, query
caches, optimistic state and business authorization. They can wrap existing
React Query/TanStack Query clients without an SDK dependency on those tools.
Do not retry mutations automatically.

The shared XML uses the same service names on every platform:

```xml
<Column state="{name:data.name, saved:null}" class="p-4 gap-3">
  <TextField model="name" />
  <Button title="Save"
    on-press="call account.save with {name:name} into result; set saved to result" />
</Column>
```

Allow read-only bindings by omitting `set`. Binding updates are snapshots, not
mutable object sharing. Serialize writes and subscription notifications with
engine turns and reject feedback loops according to existing session limits.
Keep setters synchronous in the first API, matching native bindings; asynchronous
persistence belongs in actions. Validate bindings synchronously.

Input validation completes before calling an action. Validate results and their
JSON compatibility before returning them to Rust. Asynchronous action validators
are allowed within the effect deadline. Custom props and bindings require
synchronous validators so preparation cannot yield mid-transaction. Never let
schema transforms smuggle DOM objects, dates or functions into document values.
Normalize service exceptions to safe `ActionError` values; distinguish cancellation
and ignore stale completions even if a host ignores its abort signal. Cancellation
prevents stale UI updates; it cannot undo a backend mutation already accepted.

## 6. Custom DOM and React components

Web's equivalent of a native view is a host-owned DOM adapter. Keep declared
events/commands and local refs; use stable registered names in shared XML.

Native prop decoding needs more than a generic object validator: XML literals
are strings, while bound values retain their actual types. Standard Schema
exposes validation, not field-type reflection. Supply a small origin-aware
`nativeProps` builder. A literal wrapper authorizes conversion only for literal
attributes; its inner validator still rejects a bound string such as `"3"`.

```ts
import { z } from 'zod';
import { nativeProps, literal } from '@relo-ui/web';

const RatingProps = nativeProps({
  value: literal.number(z.number().min(0).max(5)),
  label: z.string(),
});

runtime.component('Rating', {
  props: RatingProps,
  create(context) {
    const input = document.createElement('input');
    input.type = 'range';
    input.min = '0';
    input.max = '5';
    input.step = '1';
    const onChange = () => context.emit('change', { value: input.valueAsNumber });
    input.addEventListener('input', onChange);
    return {
      element: input,
      update(props) {
        input.setAttribute('aria-label', props.label);
        if (input.valueAsNumber !== props.value) input.value = String(props.value);
      },
      focus() { input.focus(); },
      dispose() { input.removeEventListener('input', onChange); },
    };
  },
})
  .event('change')
  .command('focus', { input: z.strictObject({}) }, adapter => adapter.focus());
```

The builder infers the props type, rejects unknown keys, supports optional/default
values and binding-only structured values, and preserves source context in
diagnostics. Provide explicit custom decoders as an escape hatch. Keep event
payloads JSON as on native; no required parallel event schema.

```xml
<Column state="{rating:3}">
  <Rating ref="rating" label="Your rating" model="rating" />
  <Button title="Focus rating" on-press="call refs.rating.focus with {}" />
</Column>
```

React registration wraps an ordinary application component:

```tsx
import { reactComponent } from '@relo-ui/react';

runtime.component('Rating', reactComponent({
  props: RatingProps,
  render: (props, context) => (
    <StarRating
      {...props}
      onChange={value => context.emit('change', { value })}
    />
  ),
})).event('change');
```

These registrations are alternative implementations for separate runtimes;
registering `Rating` twice in one runtime remains an error. Existing React
components keep their ordinary props and callbacks. Hooks belong inside those
components. Add command handles and child-hosting adapters with explicit opt-in;
leaf registrations stay leaves, and the existing 1–64 child bound applies.

There is one renderer for built-in primitives: DOM. The React integration uses
portals into stable custom-component hosts, preserving application context when
mounted through the React surface. React documents that portals retain context
and React-tree event bubbling, which the adapter must account for to avoid
duplicate events. [React portal reference](https://react.dev/reference/react-dom/createPortal).
For an imperative DOM mount using React registrations, create one adapter root
per surface and provide an explicit provider wrapper; context from an unrelated
React root cannot be inherited automatically.

DOM and React may not mutate the same child subtree. Decode every candidate's
custom props before engine commit or renderer update. User component render/update
exceptions after commit are renderer failures: report them and show host fallback;
do not promise arbitrary DOM side effects can be rolled back. Invalidate emitters,
commands and pending callbacks when their attachment or instance is removed.

## 7. React surface and session ownership

Keep app loading in the app's route loader/query layer. Bootstrap the async
runtime before rendering the application, or use a loading boundary. A route
component receives a stable runtime and compiled document:

```tsx
import { RemoteView, useRemoteSession } from '@relo-ui/react';
import type { ReloUI, RemoteDocument } from '@relo-ui/web';

function SettingsPage({ runtime, document }: {
  runtime: ReloUI;
  document: RemoteDocument;
}) {
  const { session, error } = useRemoteSession(runtime, { document });
  if (error) return <ErrorPanel error={error} />;
  if (!session) return <Loading />;
  return <RemoteView session={session} sizing="content" />;
}
```

`useRemoteSession` owns creation and final close; `RemoteView` owns only attachment.
Applications retaining sessions across route changes can instead create sessions
in a route/store owner and pass them directly to `RemoteView`. Do not close an
externally owned session when a surface unmounts. Make stable document changes an
explicit replacement; do not turn a new inline object/callback into a new session
on every React render. Data refreshes use `updateData`.

Create resources during committed lifecycle work, handle changing dependencies
and pending initialization, and test Strict Mode's extra effect setup/cleanup
cycle. Ensure abandoned renders, remounts and HMR leave no attachments, subscriptions
or Wasm handles. [Strict Mode reference](https://react.dev/reference/react/StrictMode).
Server imports must be safe; live surfaces are client-only initially. SSR and
hydration of remote content are a later project, not a prerequisite for embedding
a client example in a statically rendered documentation page.

## 8. Browser rendering, layout and parity

Use semantic DOM elements: buttons, inputs, textareas, images, progress controls
and appropriate grouping/table semantics. Keep browser focus, keyboard navigation,
selection, clipboard, autofill and IME buffers. Patch a control's value only when
the controlled value actually changes; prop updates must not synthesize change
events. Reconcile by Rust instance identity, retaining DOM nodes and editing state.

Use Rust's existing layout policy and flex arithmetic, with browser measurement
and CSS-pixel coordinate application. Do not silently substitute browser flex
arithmetic for the canonical engine. The first spike must prove wrapping text,
intrinsic controls, nested scrolling, content sizing and a custom React control
before committing to the placement/measurement adapter. Native controls and text
will have platform-specific metrics; the browser is not a pixel-exact iOS emulator.

Batch style writes and geometry reads. Preserve semantic DOM order even where
positioned boxes apply Rust geometry. Translate grid, overlay, scroll and popup
behavior from existing adapters; use CSS for painting and computed placement.
Observe viewport, font-loading and custom-component size changes with bounded
relayout. Prevent measurement feedback loops. Use scoped renderer styles and CSS
variables so host styles cannot accidentally rewrite built-in control layout;
do not apply a document-wide reset or require Tailwind. Custom components remain
responsible for their own internal styles and measurement contract.

Keep document class parsing and theme expansion in Rust. Paint only validated
styles, text and canonical icon commands; never insert document XML as HTML or
accept arbitrary CSS/SVG/JS. Browser image requests use the existing URL policy
plus host policy and load/cancellation behavior. Host APIs own navigation and link
intents; document content must not silently change browser location.

Motion uses shared Rust sampling with one `requestAnimationFrame` coordinator per
surface. Map CSS pixels/colors to samples, account for reduced-motion preference
and tab visibility, and preserve interrupted-animation semantics. Do not replace
canonical springs with CSS easing approximations. Presentation, scrolling and
virtualization retain browser-specific scheduling and measurements.

Publish a feature matrix from the start. Gate unsupported reachable primitives
before mounting, with a diagnostic explaining the missing web renderer capability.
Add this as internal renderer capability filtering if necessary without changing
the document envelope or allowing the parser to accept unknown tags. Never accept
a built-in and render an inert placeholder as though it were supported.

## 9. Live examples and playground

Export static, self-contained example envelopes from the existing shared
authoring/build path. Include the same composed XML definitions, theme data,
required assets and origin sidecars as appropriate. Generated exports stay in
ignored build output. Backend-dependent interactions get named, deterministic
bundled services; provide a separate opt-in example of real API integration.
The docs must clearly distinguish a mock save from a persisted backend mutation.

Each preview owns a runtime/session and uses the production SDK. Reuse the Wasm
load within its realm, lazy-mount examples near the viewport, and release sessions
when examples are discarded. Avoid initializing every documentation example at
page load.

The playground contains XML and JSON data editors, preview, source diagnostics,
an action/event/error log, Reset, viewport presets and theme/direction/motion
controls. Debounce edits, use an edit generation to discard stale validation, and
retain the last successful preview when an edit is invalid. A successful XML edit
explicitly replaces the document and resets its local state. A data edit uses
transactional `updateData` when compatible. Label reset behavior in the editor.

Run previews in a sandboxed iframe so viewport size, popups, keyboard capture and
styles stay inside the preview. Prefer a dedicated preview origin with a narrow,
validated `postMessage` protocol (source window, expected origin, channel nonce,
message version and edit generation). Enable only necessary sandbox capabilities;
do not combine same-origin script execution with a supposedly isolating sandbox
on the docs origin. If using opaque-origin sandboxing instead, account explicitly
for Wasm/asset CORS and the `null` message origin. These choices follow the
[iframe sandbox model](https://developer.mozilla.org/en-US/docs/Web/HTML/Reference/Elements/iframe).

Only bundled registrations run host code. Expose no general fetch/eval bridge to
the parent page. Apply existing document/resource budgets and bounded message
sizes; parent Reset can recreate an unhealthy preview realm. No account,
credentials or live production services are needed for normal examples. Offer
downloadable XML/data; local draft storage and URL-fragment sharing can follow,
with size limits and no server persistence required. A future editable host-code
playground needs a separate compilation and isolation design.

## 10. Implementation phases and acceptance gates

| Phase | Work | Completion gate |
| --- | --- | --- |
| 0. Portability and renderer spike | Add `relo-wasm`, browser clock, loader and narrow DOM measurement adapter | The same counter/settings fixture compiles, edits, calls a mocked async action and cancels correctly in a real browser; layout spike covers wrapped text, nested scroll and a custom React control; record Wasm size/startup/crossing costs |
| 1. Core facade and DOM MVP | Typed actions/props/bindings, navigation, session turns, basic layout/text/editors/buttons/images/scroll/icons, diagnostics and cleanup | A plain TypeScript consumer uses shared settings source; parity fixtures run through Wasm; failed decoding keeps the previous graph; unsupported features fail preflight |
| 2. React and reusable SDK alpha | `RemoteView`, ownership hook, React component adapter, API-client/router examples and npm packaging | DOM app has no React dependency; React context/custom components work; Strict Mode, route changes and multiple surfaces do not leak or duplicate effects; packed consumers load their own Wasm assets |
| 3. Docs playground milestone | Static export pipeline, curated examples, XML/data editor, isolated preview and diagnostics/log UI | A static build works without the Python server; examples use production SDK; invalid edits retain the last good preview; Reset, mobile viewport, theme and keyboard interactions work |
| 4. Broader parity | Full selection/control semantics, lists/virtualization, paging, popup/gesture/rich text/split/scrollbar, motion and component support services | Grow the published matrix feature by feature; existing shared Components gallery, motion examples and selected Airbnb/Steam interactions pass browser tests with explicitly documented platform differences |
| 5. Release hardening | Accessibility/manual browser checks, performance budgets, packaging compatibility, documentation and upgrade policy | Named browser/version matrix and bundle/startup/input/scroll measurements pass agreed budgets; installation and deployment guides work from packed artifacts |

Phases 0–3 define the first usable release: reusable DOM and React SDK plus a
curated live playground. Phase 4 expands supported examples; it does not block the
initial milestone. Register the existing Components services (calendar/query/
selection/toast timing and OTP) in `@relo-ui/components` as their required renderer
features land. Reuse portable Rust implementations where they already exist;
otherwise port the service contract with shared fixtures, keeping browser timers,
visibility and editing local. Do not copy the XML library into the npm package as
a fork.

Use `scripts/web` for doctor/build/test/dev/playground/package workflows, with a
pinned Node/package-manager version and lockfile. Put JS dependencies, generated
glue, `.wasm`, bundles, reports and screenshots under ignored paths. Adding the
Wasm crate must not make ordinary native builds require web tooling. Update
`scripts/rust test` as needed so target-specific Wasm exports do not break native
workspace format/lint/test checks.

## 11. Verification and remaining decisions

Run existing `core-parity`, `builtin-contracts`, `runtime-traces`, `layout-parity`
and motion fixtures through the browser boundary. Compare authored expected
results and Android behavior, including Unicode keys, duplicate JSON keys, literal
coercion, model-before-handler ordering, synchronous forwarding, stale effects,
timeouts and failed-preparation recovery. Test actual Wasm exports, not a JS engine
substitute.

Use browser integration tests in Chromium, Firefox and WebKit for DOM/React
mounting, editing/composition, selection, keyboard/focus, scrolling/paging,
presentation, resize, accessibility relationships and lifecycle cleanup. Include
manual screen-reader and touch/IME checks; emulated engines are not a complete
substitute for Safari/iOS and Android-browser runs. Test the static playground
with its production CSP, Wasm MIME/CORS headers and base path. Check installation
from packed npm artifacts with a modern SPA bundler, a bare ES-module page and a
client island in an SSR framework. Select and pin exact supported versions during
the spike rather than claiming unverified compatibility.

Run native regression checks when shared Rust behavior changes, using
`scripts/android` and `scripts/ios`. Documentation-only planning does not require
building or changing native implementations.

The main requirements are settled. Recommended defaults for remaining details:

- Support current Chrome, Firefox and Safari families, including mobile browsers;
  record exact minimum tested versions before release.
- Prioritize counter, settings/API action, host binding, custom DOM/React component
  and a small composed Components example. Add the full Components gallery and
  reference apps as parity grows.
- Keep v1 client-rendered and statically deployable. Defer remote-content SSR,
  arbitrary host-code execution and mandatory workers.
- Set numerical download/startup/typing/scroll budgets after phase-0 measurements
  on representative mobile hardware. Report compressed Wasm, JS and editor costs
  separately; editor dependencies must not enter ordinary SDK consumers.

The highest-risk engineering choices are browser measurement with canonical Rust
layout, synchronous controlled events across React adapters, and deployment of
Wasm/isolated preview assets. Resolve those in the initial spike before expanding
the primitive catalogue.
