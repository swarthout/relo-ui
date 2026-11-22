# ReloUI: technical design

Status: document contract and integration design, revision 17
Date: 8 October 2026
Scope: shared document contract; Android View and UIKit rendering, with Compose and SwiftUI hosting
Product: Relo; top-level Swift package/product: `ReloUI`

Naming convention: the runtime entry point is `ReloUI` (formerly `RemoteUI`). Keep descriptive public types such as `RemoteDocument`, `RemoteSession`, `RemoteView`, `RemoteViewController` and `RemoteNavigation`. Brand the package/modules as `ReloUI`, `ReloCore`, `ReloUIKit` and `ReloSwiftUI`; do not add an extra UI segment to platform module names.

Revision 13 adds the Android renderer alternatives, tradeoffs and recommendation in Section 20. Revision 12 changes implementation order to Android first and defers Fragment-backed custom components; the local toolchain and smoke scaffold are documented in [Android development setup](../development/android.md).

Revision 15 adds `Icon`, a single-child `Pressable`, a controlled zero-based `page` prop on paged horizontal `Scroll`, semantic `success`/`on-success`/`warning` colors, and `line-through` text styling. `Icon` accepts portable names validated by the contract; renderers map them to platform symbols. `Pressable` supplies one accessible press target around a composed child. `page` is a nonnegative integer valid only when horizontal paging is enabled; changes scroll to that page, clamped to the available range, and settled user scrolling still emits `pageChange`. These additions let the Airbnb and Steam photo cards, galleries, and purchase panels be server-defined components. Revision 14 adds optional horizontal `Scroll` paging and a settled-page event. `paging="true"` is valid only with `axis="horizontal"`; omission keeps free scrolling. The renderer snaps to viewport-width pages and emits `pageChange` with `{index, count}` using a zero-based index when the settled page or page count changes. `scrollTo` on a paged Scroll snaps to the nearest page. A viewport resize preserves the current page where possible. Authors should use `on-pageChange.latest` when updating a page counter so a rapid second page change supersedes a pending first handler.

This document specifies an embeddable server-driven native UI library. It incorporates the approved design changes: host-owned navigation, a single UIKit renderer, reusable template components, explicit state ownership, lightweight behavior scripting, registered native functionality, and convention-based document delivery. Revision 11 allows a bare rendered XML root, reserving the UI wrapper for definitions plus an explicit invocation. Template importing and bundling follow each server framework’s idioms, with Python composition in the shared-component example. It retains self-contained destination responses, HTTP caching and the Android version baseline. Resolved recommendations are removed from Section 21. It retains revision 4’s block grammar, where XML-normalized scripts need separators only between ordinary commands. The design incorporates attribute-based state, bindings and event scripts, compact component definitions, and class-based styling backed by native theme tokens. It retains implicit entry/dependencies, fixed default protocol semantics and a single host runtime.

Implementation status: both native renderers now delegate portable semantics to the shared Rust engine. API snippets below retain design sketches and should be checked against the current [Android](../../android/examples-app/README.md) and [iOS](../../ios/README.md) guides before copying. SwiftUI provides a UIKit hosting product. The Android smoke app demonstrates Compose hosting with AndroidView. Native SwiftUI rendering and custom SwiftUI component registration remain deferred. The Go example illustrates standard-library delivery of the document contract, rather than a maintained runnable application.

## 1. Goals and boundaries

The first integration must fit inside an existing screen. Adding one remote settings section should require a Swift package, a document, and a runtime connecting existing services. It must not require an application entry-point change, a navigation rewrite, a JavaScript toolchain, or a new global store.

API design principle: convention over configuration. Ordinary mounting and registration require no authored schemas or parallel type declarations. Prefer existing host types, derived template conventions and SDK-owned defaults; make behavior precise in the implementation and reference documentation. The SDK owns validation machinery, staging, lifecycle defaults and resource budgets; hosts supply ordinary types and simple registrations.

The library owns a mounted UI surface, its component instances, local state, template evaluation, native view updates, and behavior tasks. The host owns application navigation, authentication, business services, durable application state, network policy, permissions, analytics policy, and fallback presentation.

The server selects and composes capabilities already supported by the installed client. Local input and state changes work without a server round trip. New native capabilities still require a client release; new compositions of available components do not.

Initial deployment target: iOS 16, chosen to provide a practical SwiftUI integration baseline. Use Swift concurrency and Swift Package Manager. Android integration is specified in Section 20. Historical rollout sequences below describe the original implementation plan. The document and interpreter must not embed UIKit/Android objects or Swift/Kotlin type names.

Non-goals for the initial implementation: CSS compatibility, a JavaScript or Lua runtime, arbitrary native reflection, downloaded native plugins, a navigation framework, a general application state framework, automatic offline write replay, an independently published component package resolver, or automatic state migration across arbitrary template updates.

## 2. Architecture and package structure

| Module | Responsibility |
| --- | --- |
| `ReloCore` | Document decoding, XML parsing, contracts, expression/script AST, validation, instance graph, state and reconciliation |
| `ReloUIKit` | Native primitive adapters, measurement, view/controller containment, lists, focus and accessibility |
| `ReloSwiftUI` | `RemoteView` wrapper for UIKit hosting; custom SwiftUI component registration deferred |
| `ReloUI` | Convenience product re-exporting the normal public entry points |

Do not require a separate networking module to mount content. Optional loading helpers can be added after the core works. Parsing and validation may run off the main actor; instance state, event dispatch, and UIKit mutations run on the main actor. Asynchronous host operations must suspend rather than perform blocking work on that actor.

The processing pipeline is decode envelope → parse template and scripts → validate requirements/contracts → build immutable document plan → mount/reconcile component instances → update native views. Keep source offsets on all parsed nodes and instructions.

Separate three identities: representation hash/ETag for delivery and optional document metadata for diagnostics; surface session for the lifetime of one mount; component identity for preserving local state. A revision is never implicitly a component reset key.

## 3. Document and delivery format

Use an ordinary JSON envelope containing source and optional data. The basic public model is source + data + host bindings. No entry field, requirements manifest, document ID, revision, or compatibility handshake is required.

```json
{
  "data": {
    "name": "Scott",
    "notifications": true
  },
  "source": "<Text bind-text=\"data.name\" />"
}
```

`source` is required; `data` must be a record and defaults to an empty record. An optional `format` defaults permanently to 1. Omission never means “the installed SDK's latest semantics.” Unsupported explicit formats fail before mounting. Optional `id` and `revision` are diagnostic metadata only. Unknown envelope metadata is ignored; unknown XML syntax, props and script commands are errors. The removed `entry`, `requires`, and envelope `props` fields are rejected with a migration diagnostic rather than silently ignored.

A mountable XML document has one rendered root element. When no template definitions are included, use that element directly without a `UI` wrapper:

```xml
<Column class="p-4">
  <Text text="Hello" />
  <Button title="Continue" on-press="navigate 'next'" />
</Column>
```

When the document includes definitions, `UI` groups them followed by exactly one rendered root invocation:

```xml
<UI>
  <Component name="Greeting" props="name">
    <Text bind-text="props.name" />
  </Component>
  <Greeting bind-name="data.name" />
</UI>
```

A redundant `<UI><Column /></UI>` is accepted, but examples omit it. XML still requires one document element: multiple sibling invocations must be placed inside a rendered container such as Column, not directly under UI. Whitespace, comments and an XML declaration do not count as elements; non-whitespace text outside rendered elements is invalid. UI is document-only and cannot be nested. It creates no view, state scope or identity boundary; both forms normalize to the same rendered-root semantics. Explicit document replacement still resets state as specified in Section 9.

A standalone `<Component name="Greeting"><Text text="Hello" /></Component>` is a valid server-side definition file, but is not a mountable document. It never implicitly invokes itself; the server must bundle it with an explicit rendered root. Definitions do not render. The root can be a custom component or an ordinary layout container; neither a magic component name nor definition order selects it. Zero or multiple roots are errors. In the document-root lexical scope, read-only `data` supplies the envelope data. Component definitions receive explicit props and do not implicitly capture document data. Any rendered element, including a layout root, can declare local state. The document root forms an implicit component boundary; its emitted events are forwarded to the session host callback, as are events from a named component used as the root.

`RemoteDocument(source:)` also accepts bare XML with empty data and format 1. A transport may deliver bare XML as `application/xml`; the loader selects that decoding path explicitly. The Go example uses JSON throughout. Templates may be bundled with the app or downloaded. Both use the same self-contained document format and reference installed native components by registration name. Duplicate names and shadowing installed components are errors; there are no runtime imports or package downloads. A convenience API for separately registered client-bundled template definitions remains an open extension question in Section 21; the default path does not depend on it.

Preflight derives dependencies by walking the root and transitively reachable component definitions, including all branches and handlers within them. It resolves component names, action names, local commands and supported routes against host registrations. An unused definition is still parsed and checked for language syntax, but its unavailable native dependencies do not prevent mounting. Cycles reachable from the root fail validation. Missing components/actions/commands never become silent omissions or no-ops. Built-in/template prop names and supported event names are checked statically. Custom native props are decoded and validated when their values are evaluated, before their adapter updates; a never-mounted branch cannot have its entire custom prop shape proved without a schema. Initial evaluated-input failures take the host fallback path. Action/command payloads are decoded at invocation. These limits do not weaken reachable name/dependency checks.

A missing navigation adapter fails preflight when navigation is reachable. Routers may optionally implement synchronous `supports(route:)` returning true/false; false fails preflight. The default is unknown, allowing mounting with runtime rejection if a route is unavailable. This does not bypass host authorization or current presentation checks.

Basic request:

```http
GET /ui/settings HTTP/1.1
Accept: application/json
If-None-Match: "previous-response-hash"
```

Compatibility negotiation is an optional optimization for large deployments, not part of basic mounting. A loader may derive action/component names from registrations and include generated compatibility metadata so the server selects a matching document. Routers need not enumerate destinations. No hand-maintained feature list, endpoint or manifest is required; the exact optional negotiation transport is deferred. Without negotiation, the server targets a known client population and incompatible responses take the host fallback path.

Use HTTP ETags or a content hash for representation changes. Host credentials use existing transport. Personalized responses must not enter shared caches; a 304 requires a matching validated body partitioned by account, locale and any selection metadata. If optional request metadata selects a different representation, its cache key and Vary behavior must reflect that selection. Document metadata never determines component identity or resets.

### Multi-file authoring and self-contained responses

Each server implementation composes templates using its language and framework conventions, just as web frameworks compose HTML partials. Relo defines the delivered source + data document, not an import tag, server module format, filename convention or mandatory build tool. Python can import partial groups, Go can use ordinary code and embedded templates, and a web framework can use its existing include/partial machinery.

A destination response contains its complete set of template Component definitions once, followed by one rendered root inside UI in the existing source string. If there are no definitions, the source can be the rendered root alone. Initial data travels in the same envelope. XML templates contain ordinary component definitions and invocations; the server assembles them before delivery. The client does not resolve files, discover URLs or require a new format version.

The [shared Python backend](../../backend/README.md) selects component paths in
its catalog and assembles complete screen documents in ordinary server code:

```python
from app.documents import load_documents

document = load_documents()["shared-explore"]
# Serialize document with the server's ordinary JSON response helper.
```

Each selected file contains one Component definition, and each screen contains
one rendered root. The assembler rejects duplicate component names. Missing
references and recursive template instantiation remain SDK preflight errors;
native registrations are checked by the client. No dependency declarations or
server paths are added to the delivered XML.

A shared definition creates independent component instances: local state, refs
and tasks do not become global. Cross-screen application state uses host
bindings/services; slot scopes and explicit event forwarding are unchanged.
The runnable travel screens share templates and host favorite state. See the
[authoring guide](../examples/authoring.md) for composition, state and delivery.
Native view/action/binding names remain host registrations, not downloaded code.

Build source graphs once per release and inject personalized data through ordinary JSON serialization at request time. Keep source hashes independent of data for optional immutable parser-plan reuse, but never use a source-only validator for a full source-plus-data HTTP response. Reuse of a cached syntax plan does not reuse session state or skip registration/theme-dependent validation.

### Cache policy for bundled templates

The initial delivery policy is a full first response, ETag revalidation, and host data updates. Use the host’s standard HTTP client and server middleware. Personalized responses can use private, no-cache; sensitive responses can use no-store. A 304 reuses a matching stored complete representation; if none exists, fetch a complete response. Partition account caches and include representation-selecting headers in Vary. [HTTP caching](https://www.rfc-editor.org/rfc/rfc9111.html)

A validator represents source and data together. If either changes, a full-envelope request returns the changed representation. Compression/conditional requests are HTTP concerns, not per-component protocols. Ordinary HTTP caches do not deduplicate a component inside two different response bodies. The baseline accepts that cost; separate immutable bundle URLs plus data requests are a future conventional option if measurements justify extra cold-start requests. [HTTP representation semantics](https://www.rfc-editor.org/rfc/rfc9110.html)

After mounting, existing host services update observable bindings or supply a complete replacement root data record through updateData. They do not have to refetch templates. When reloading a full response into a retained session, unchanged source/format uses updateData; changed source uses replace and its reset semantics. An ETag change caused only by data must not reset drafts. A successful 304 on an already active session needs no repeated update. Component-cache inventories, multipart delta bundles and a client module loader are out of scope.

## 4. Complete settings template

The [runnable examples index](../../examples/README.md) links to maintained settings, map, feed, commerce, travel and chat implementations and their launch commands.

Save this block as `settings.xml` beside the Go server in Section 14. Ordinary XML attributes carry literals; `bind-*` carries pure expressions; `on-*` carries command strings. No XML namespace declarations are needed. Block keywords delimit structure; semicolons separate ordinary commands. Newlines are formatting only, so XML attribute whitespace normalization preserves the script grammar.

```xml
<UI>
  <Component name="SettingsRow" props="title">
    <Row class="gap-3 items-center">
      <Text bind-text="props.title" class="font-body text-primary flex-1" />
      <Slot />
    </Row>
  </Component>

  <Component name="SettingsPanel" props="initialName, initialNotifications">
    <Column state="{name: props.initialName,
                    notifications: props.initialNotifications,
                    saving: false, error: null}"
            class="gap-3 p-4 bg-surface">
      <Text text="Account settings" class="font-title text-primary" />
      <TextField label="Display name" model="name"
                 bind-enabled="not saving" contentType="name" />
      <SettingsRow title="Notifications">
        <Toggle label="Notifications" model="notifications"
                bind-enabled="not saving" />
      </SettingsRow>
      <Text if="error != null" bind-text="error"
            class="font-body text-danger" />
      <Progress show="saving" label="Saving settings" />
      <Button title="Save" class="button-prominent"
              bind-enabled="not saving and name != ''"
              on-press.busy="saving"
              on-press="
                let draft be {name: name, notifications: notifications};
                set error to null;
                try
                  call settings.save with draft into saved;
                  set name to saved.name;
                  set notifications to saved.notifications;
                  emit saved with saved
                catch failure
                  set error to failure.message
                end
              " />
      <Button title="Privacy" class="button-plain"
              on-press="navigate 'privacy'" />
    </Column>
  </Component>

  <SettingsPanel bind-initialName="data.name"
                 bind-initialNotifications="data.notifications" />
</UI>
```

Initial props initialize a local draft once. The Save handler snapshots the draft, while its busy binding disables edits through completion; a delayed success therefore cannot overwrite newer edits. The host action returns canonical values. Static `emit saved` establishes the component's output event without a separate declaration. Opening Privacy delegates to the host and preserves the settings session.

The element owning `state` owns the state lifetime. Updating document data updates props and bound presentation, but does not rerun that initializer. Native model type checks establish that TextField uses a string and Toggle uses a boolean. Contract violations produce an error, not coercion.

## 5. Attribute API and reusable components

### One meaning for each attribute family

| Syntax | Meaning |
| --- | --- |
| `title="Continue"` | Literal component prop |
| `bind-title="name"` | Pure reactive expression producing a prop |
| `state="{name: ''}"` | Initialize an element-owned state scope once |
| `model="name"` | Bind the editable value/change convention |
| `on-press="toggle expanded"` | Inline command sequence |
| `on-change.latest="..."` | Handler that supersedes its previous invocation |
| `on-press.busy="saving"` | Companion metadata tracking handler activity in a boolean field |
| `show="expanded"` | Retain instance/state but hide layout and accessibility |
| `if="available"` | Conditionally mount/unmount |
| `ref="email"` | Scoped native command target |
| `class="p-4 font-body"` | Static styling classes |
| `bind-class="props.classes"` | Reactive full class string |

There is no expression interpolation in ordinary attributes. `bind-text="'Hello, ' + name"` replaces `text="{...}"`. For native props, literal decoding follows the adapter's property contract: `enabled="false"` is boolean, not a nonempty string. For untyped template props, literals are strings; use `bind-initiallyOpen="false"` for a boolean. Do not infer types from defaults or guess that a string containing digits is a number. `state`, `model`, `if`, `show` and modifier attributes have dedicated parsers.

Reserved attribute families are not forwarded as component props. Duplicate literal/bound versions of a prop are errors; `class` and `bind-class` are also mutually exclusive. An element may have `model` and an explicit change handler under the ordering rule below. Unknown component props, handler modifiers and directives are errors.

### Native prop decoding without authored schemas

Infer native props from the adapter’s Props type or registration closure. Use ordinary Decodable/Codable types; no second field list or schema builder is required. Built-in definitions live inside the SDK. The attribute decoder preserves literal versus bound origin: a literal read as String remains text, one read as Bool accepts exactly true/false, and one read as a number uses the language’s decimal number syntax. Integer reads require an integral, in-range value; all numeric values must remain finite binary64 values. Lists/records use expressions. Bindings retain their evaluated JSON types and never gain string-to-number coercion.

```xml
<Badge name="Scott" count="3" />
<!-- A native Int count decodes 3; bind-count="'3'" is a type error. -->
```

Missing required values and wrong types produce source-located errors. Null is distinct from omission; ordinary optional decoding may accept either. Swift stored-property defaults do not automatically become decoding defaults: use optional values with a fallback or an ordinary custom decoder. Kotlin’s SDK decoding adapter follows the same wire rules using ordinary host serializers, without a Relo-specific domain type hierarchy.

After successful decoding, reject supplied prop keys that were neither decoded nor explicitly read as intentionally ignored by the custom decoder. Enumeration/contains checks alone do not consume keys; an explicit decodeNil check accepts a key only when its value is null. Apply the rule at each decoded record container. Decoding a dictionary deliberately accepts its dynamic keys. This validates the actual decoding path, not all hypothetical inputs of a custom decoder. No reflective schema discovery or value-reader registration overload is part of v1.

### Compact definitions and props

```xml
<Component name="Disclosure" props="title, initiallyOpen=false">
  <Column state="{expanded: props.initiallyOpen}" class="gap-2">
    <Button bind-title="props.title" class="button-plain"
            on-press="toggle expanded" />
    <Column show="expanded">
      <Slot />
    </Column>
  </Column>
</Component>
```

Use it as `<Disclosure title="Delivery details">...</Disclosure>`. A component has exactly one direct rendered root; there is no Template wrapper. A `props` signature is a comma-separated list of identifiers with optional constant-expression defaults. Commas inside quoted strings or nested record/list defaults do not split parameters. Omitted `props` means no user props. Required omissions and unknown inputs are errors. Props are read-only; callers cannot mutate them through a binding.

Values are null, boolean, finite binary64 number, string, list or string-keyed record. Use strings for exact IDs/decimal money. Records have no prototype or executable members. Template props need no domain schema. Adapter/action decoding and expression operations still enforce their value requirements; Codable is not an automatic schema generator. Defaults supply values, not inferred type annotations.

### Slots and events by convention

Children supplied at a component invocation fill its default Slot. `<Slot name="control" />` accepts `<Fill slot="control">...</Fill>` for a named slot. No Slots declaration is needed. Missing content renders the outlet's fallback children or nothing. Multiple fills for one slot, undeclared slot names, or multiple outlets for the same name are errors in v1. Outlets are derived from the component definition. Default children and an explicit default Fill cannot both be supplied.

Fill content executes in the caller's lexical scope, even when rendered inside a callee. Callee private state does not leak into it. Emission from fill content targets the caller's component boundary. This is why SettingsRow can receive a Toggle bound to the SettingsPanel draft without exposing that draft to SettingsRow.

Static emit commands in a component's own lexical template define its output event names. Definitions cannot nest. Do not include emits from caller-provided fills when deriving a callee’s output names. Native registrations name their events once with `.event("change")`; adapters do not also supply an event-name list. A parent listening to an unknown output event fails preflight. Payloads are JSON values, checked at use/decoding rather than through an authored Events block.

`event` is the event payload. Events do not bubble through arbitrary ancestors. A wrapper forwards explicitly, for example `on-change="emit change with event"`. Queue output delivery after the current synchronous script segment. Root events reach the nonthrowing host callback at a safe dispatch boundary (Section 9); the host handles errors in its own callback work.

### One model convention for native and template components

```xml
<Component name="QuantityPicker" props="value">
  <Row class="gap-2">
    <Button title="−" bind-enabled="props.value > 0"
            on-press="emit change with {value: props.value - 1}" />
    <Button title="+"
            on-press="emit change with {value: props.value + 1}" />
  </Row>
</Component>
```

`<QuantityPicker model="quantity" />` expands to `bind-value="quantity"` and a change handler assigning `event.value` to quantity. The target must be an existing writable local-state path or explicitly writable `host.name` binding. Native inputs and template components use the same `value` prop and `change` event convention. Missing change support is a preflight error. Built-ins/template signatures also check value support statically; custom native components check it through actual props decoding. A change payload must be a record containing value (including explicit null where accepted); a missing value is an error before assignment. Built-in value types and writable-host validation run before model assignment. Custom native props are decoded during preparation of the affected render, without a separate model descriptor.

Native and template events use one FIFO dispatch rule: at each event’s dispatch, validate and assign model, then apply drop/latest filtering and start the explicit handler. Model updates occur for every accepted change even if the handler is dropped or superseded. Each handler starts its synchronous segment before the next queued event is dispatched; queued template output follows the same rule. Explicit `value`/`bind-value` cannot coexist with model. Programmatic value patches never synthesize user-change events.

### Conditional content and collections

`show` is a boolean expression retaining logical and native state while excluding content from layout/accessibility. `if` evaluates in the surrounding scope before the element's own state initializes; false means no instance. It cannot read state introduced on that same element. Both branches remain part of static dependency validation. An explicit complementary `if` provides alternate content; there is no special Else element in v1. Avoid combining show and if on one element.

Small repetition remains structural: `<For each="item" in="props.items" key="item.id">...</For>`. Attributes `in` and `key` are expressions. Lists provide virtualization:

```xml
<List bind-items="props.products" class="fill">
  <Item name="product" key="product.id">
    <ProductRow bind-product="product"
                on-select="emit selected with event" />
  </Item>
  <Empty>
    <Text text="No products" class="font-body text-secondary" />
  </Empty>
</List>
```

The item variable is immutable and local to each item template. General scoped slots remain deferred. Keys are explicit unique strings/numbers; duplicates fail. Fixed nodes may use a literal key or bind-key expression. Repetition variables cannot shadow state names or reserved roots.

### Structural grammar and evaluation order

In a mountable document, definitions are direct UI children only. A standalone Component element is allowed as a server partial, not as a mountable document root. Structural elements have fixed placement rules; they do not render native views or accept ordinary component props.

| Element | Allowed attributes and children |
| --- | --- |
| UI | Optional document wrapper; no attributes; zero or more component definitions followed by exactly one rendered root |
| Component | name and optional props; exactly one rendered root |
| For | each, in, key; one or more rendered child templates; key evaluates with the immutable item variable |
| Slot | Optional name; fallback rendered children; only inside a component definition |
| Fill | slot; rendered children; only as a direct child of a template invocation |
| List | Ordinary List props/directives; exactly one Item followed by at most one Empty |
| Item | name and key; exactly one rendered root; only inside List |
| Empty | No attributes; exactly one rendered root; only inside List |

Rendered roots are native or template component elements; UI/Component/For/Slot/Fill/Item/Empty cannot replace a required single root. Structural elements do not accept state, if, show, class, model, ref or handlers; put those on a rendered container within them. Slots may occur inside conditional containers, but outlets and duplicates are still derived statically. Leaf controls (including Button, Text, Icon and editable controls) accept no children. Row/Column/Overlay accept rendered children and permitted For/Slot expansion. View accepts at most one child; Scroll and Pressable require exactly one. Pressable's child is visual content and Pressable owns the accessible press target. Custom native components are leaves in v1; use a template wrapper to compose children around them.

On an ordinary rendered element, evaluate if in outer scope first; false skips its key/state/prop evaluation but not static dependency checks. If mounted, resolve key in outer scope, establish identity, initialize its state once, then evaluate remaining props/show/classes in that state scope. Repetition establishes the immutable item variable before evaluating its key; keys cannot read child state. Reconcile all candidate values before native commit. show and if may coexist with these rules, though a single directive is usually clearer.

## 6. Scope, state, identity and reconciliation

| Value | Owner and mutation | Lifetime |
| --- | --- | --- |
| `data` | Host; read-only in document lexical scope | Explicit updateData call |
| `props` | Caller; read-only in component definitions | Parent input updates |
| Bare state names | Element state scope; explicit writes | Owning instance |
| `host.name` | Host; explicit observable binding | Session subscription |
| Handler locals and event | Immutable invocation values | One invocation |
| Native editing/scroll state | Adapter | Stable native node identity |

A state record initializer can read surrounding state, props/data available in its lexical scope, and literals. It cannot call native actions or refer to its own fields during initialization. Its keys declare the scope's writable fields. Nested scopes may read/write outer fields but may not redeclare their names. Sibling scopes may reuse names; they are not mutually visible. Component boundaries reset state visibility. Missing identifiers are errors, not implicit global values.

Locals, state keys, refs and item variables must not shadow reserved names `data`, `props`, `host`, `event`, or `refs`. Locals/item variables also cannot shadow visible state names. Refs are addressed only through refs.name; no global selectors exist. Refs can repeat in independent components or repeated item scopes; otherwise duplicate refs in the same lexical scope are errors.

A named component invocation's directive attributes evaluate in the caller scope; its definition evaluates inside the isolated callee scope. State declared on an invocation belongs to the caller-side element instance and is accessible to caller-authored handlers/fills, not to callee internals. A plain root container establishes the document's implicit output boundary. This preserves simple ad hoc interactions without requiring named components.

State has JSON value semantics; writes copy affected paths rather than share mutable aliases. `set name to ...` resolves an existing state field; nested paths require existing records. No implicit field creation, assignment to props/data, or mutable handler locals is allowed. Host binding setters are synchronous and validated; async persistence belongs in actions. A busy field is runtime-owned while its companion handler exists and cannot be separately written/model-bound.

Identity remains parent identity + template site + explicit key when supplied + component type. Repetition keys replace positional identity within that repeat. Moving keyed items preserves their scopes; changing type/key, reparenting or removing an if branch destroys them. show preserves them. A revision/hash or appearance change never resets identity.

`try session.updateData(newData)` replaces root data and reconciles without rerunning state initializers. `try session.reset(data: newData)` prepares reinitialized local state using current source. `try session.replace(document: next)` prepares new source and a reset. The SDK stages candidate data, graph and decoded/validated prop patches before committing any host update; preparation invokes no host writes/actions and installs no new subscriptions. Decoding, validation or preparation failure preserves old data, local state, tasks and presentation. Reset/replacement cancels old tasks only on successful preparation and commit. Unexpected native commit failures cannot promise rollback (Section 15). Logout closes the session and account-scoped subscriptions/cache.

Expressions are pure. Preparation subscribes to executed data/host/state field reads and retains unchanged instances and metadata. Conditional branches and dynamic indices retain only the reads they execute; caller fills use their caller scope. Event targets read data from the accepted stage and host values from the live binding owner, including after an await. Patch only changed native props. Batch state writes during a synchronous handler segment, flushing before awaits and at completion. A failure does not roll back earlier local assignments or remote effects. Offscreen list cell disposal is not logical state destruction; Section 8 specifies item lifetime.

At a script-segment flush, evaluate/validate the complete affected render batch before native mutation. A binding/prop/style failure retains the last coherent render, reports through onError once per failed flush, and can recover on a later valid change. Earlier script state writes are not rolled back. Deferred render errors are not caught by an earlier script try; expression failures during command execution and direct action/command failures remain catchable. Invalid built-in model values are rejected before assignment; custom decoder failures follow the render-batch rule.

## 7. Inline behavior language

Use hyperscript-style sequential commands over a small interpreter, with Alpine-inspired local data/model conventions. These are inspiration, not JavaScript or hyperscript compatibility. See [Alpine data](https://alpinejs.dev/directives/data), [Alpine model](https://alpinejs.dev/directives/model), and [hyperscript async transparency](https://hyperscript.org/docs/async/).

### Commands and expressions

| Command | Meaning |
| --- | --- |
| `let draft be expression` | Immutable invocation-local snapshot |
| `set name to expression` | Assign an existing writable state path |
| `toggle expanded` | Invert a boolean state path |
| `call settings.save with draft into saved` | Await named host action; bind optional result |
| `call refs.email.focus` | Await command on mounted local native target |
| `emit saved with saved` | Queue output event from current component boundary |
| `navigate 'privacy'` / `present 'filters' with payload` | Await host acceptance or rejection |
| `dismiss` | Request closing the host destination |
| `if expression then ... else ... end` | Boolean conditional |
| `try ... catch failure ... finally ... end` | Ordinary error handling and cleanup |
| `return` | Finish invocation, running finally blocks |

`with` defaults to an empty record for calls/navigation and null for emit. `into` introduces an immutable local after success. No named handler references: every on-* value is a command sequence. Native action names, routes, event names and command refs are statically named; payload expressions are dynamic. Native bindings own authentication, persistence, retries and complex workflows. Scripts own small local presentation and orchestration.

Expressions support JSON-like literals; field/index access; arithmetic; equality/comparison; parentheses; not/and/or; and null coalescing. They have no calls, methods, assignments, functions, dynamic evaluation or loops. Operator precedence, lowest first: ??, or, and, equality, comparison, addition/subtraction, multiplication/division, unary, access. Binary levels associate left-to-right; and/or/?? short-circuit. No implicit coercion: + takes two strings or two numbers. Structural equality applies to JSON values; division by zero and nonfinite arithmetic fail. Missing record fields yield null; unbound identifiers, invalid indices, field access on non-records and indexing unsupported values fail.

The following fixed rules complete the expression surface; hosts cannot configure them:

- Identifiers match `[A-Za-z_][A-Za-z0-9_]*`, excluding command/block keywords, true, false, null, not, and, or. Record keys may be identifiers or strings; duplicate keys after escape decoding are errors. JSON envelope/data duplicate keys are also rejected.
- Numbers use JSON decimal syntax (no leading plus, leading zeros, hexadecimal or nonfinite literals). In expressions, a leading minus is unary negation; exponent signs belong to the number token. Arithmetic is binary64; unary minus and +, -, *, / require numbers except the existing two-string + case. No remainder or exponentiation operator exists in v1.
- Equality operators are == and !=; unlike types are unequal. Lists compare elements in order; records compare key/value sets irrespective of insertion order. Numbers compare numerically, so -0 equals 0. Keys are type-sensitive: string '1' differs from number 1; numeric 1 and 1.0 are the same key.
- Comparison operators <, <=, >, >= accept two numbers or two strings of the same type. Strings compare lexicographically by Unicode scalar values without locale or normalization; equality and record-key lookup use that same exact scalar sequence. Reject unpaired surrogate escapes. Native Swift/Kotlin default string comparison must not change these rules.
- not/and/or and all conditions require booleans; and/or return booleans. ?? returns its left operand unless null, otherwise its right. Only the selected short-circuit operand is evaluated.
- Dot access requires a record. Bracket access takes a string key for records or a finite integral zero-based index for lists; negative/out-of-range indices fail. Strings are not indexable in v1. Missing record keys yield null; further access on null fails.

```ebnf
expression = coalesce ;
coalesce   = logicalOr, {"??", logicalOr} ;
logicalOr  = logicalAnd, {"or", logicalAnd} ;
logicalAnd = equality, {"and", equality} ;
equality   = comparison, {("==" | "!="), comparison} ;
comparison = sum, {("<" | "<=" | ">" | ">="), sum} ;
sum        = product, {("+" | "-"), product} ;
product    = unary, {("*" | "/"), unary} ;
unary      = ("not" | "-"), unary | access ;
access     = primary, {".", identifier | "[", expression, "]"} ;
primary    = number | string | "true" | "false" | "null" | identifier
           | "(", expression, ")" | list | record ;
list       = "[", [expression, {",", expression}], "]" ;
record     = "{", [field, {",", field}], "}" ;
field      = (identifier | string), ":", expression ;
```

No trailing commas are accepted. Constant prop defaults use this grammar without identifiers that reference scopes; record field names remain allowed. Native action names are exactly two nonreserved identifier segments, e.g. settings.save. Registration and script parsing use the same rule; refs is reserved for local commands. Component/ref/event/command/binding names are single identifiers. Routes remain nonempty static strings chosen by the host.

let/into locals live from their declaration to the end of their lexical block. Each if branch and try/catch/finally body is a separate child block; catch’s error name exists only in catch. Outer locals are visible inward, but duplicate or shadowing local names are errors. A local declared inside try is not visible in catch/finally or after end. State remains the mechanism for values shared across blocks. Return runs finally blocks; an error thrown in ordinary finally replaces a pending ordinary error/return, while cancellation retains its special cleanup restrictions.

All attributes are ordinary XML: escape ampersands, less-than signs and matching quotes. XML normalizes literal attribute newlines to spaces. The script lexer treats whitespace outside strings uniformly, including newlines preserved by character references; line breaks never terminate commands. No special XML parser or newline preservation is required. Strings support single/double delimiters and JSON-style escapes plus escaped single quote. Script comments are omitted in v1; use XML comments outside attributes.

`then` terminates an if condition. The keywords try, else, catch followed by one identifier, finally, and end delimit blocks without semicolons. Consecutive ordinary commands require a semicolon. An ordinary command followed by a compound statement also requires a semicolon. A compound statement ends at its matching end and can be followed by another statement without punctuation. The last ordinary command in a block may omit its semicolon because a block terminator or end of attribute already delimits it. Optional trailing semicolons after commands or completed compound statements are accepted; the formatter omits redundant ones. Semicolons immediately after block headers are not part of the canonical grammar.

```ebnf
script    = block ;
block     = { compound, [";"] | simple, ";" }, [simple] ;
compound  = ifStatement | tryStatement ;
ifStatement = "if", expression, "then", block,
              ["else", block], "end" ;
tryStatement = "try", block,
               ("catch", identifier, block, ["finally", block]
                | "finally", block), "end" ;
simple    = "let", identifier, "be", expression
          | "set", writablePath, "to", expression
          | "toggle", writablePath
          | "call", callable, ["with", expression], ["into", identifier]
          | "emit", identifier, ["with", expression]
          | ("navigate" | "present"), string, ["with", expression]
          | "dismiss" | "return" ;
callable  = identifier, ".", identifier
          | "refs", ".", identifier, ".", identifier ;
writablePath = identifier, {".", identifier}
             | "host", ".", identifier ;
```

The parser stops a block at its appropriate else/catch/finally/end token or end of script and tracks nesting. These are keywords outside string literals, not substring delimiters: a string containing “end” never closes a block. Bare identifiers cannot be reserved command/block keywords; record fields with those names can use quoted keys and string-key indexing. Expressions retain their defined precedence and stop only at valid grammar boundaries; a newline cannot repair a missing semicolon. A try requires catch or finally, as the production specifies. WritablePath still requires lexical resolution: props/data/refs/event/locals are not writable. Reads after an await see current state/props/data; event and locals remain invocation snapshots.

For example, inside a scope providing accepted and error:

```xml
<Button title="Continue"
        on-press="
          if accepted then
            navigate 'checkout'
          else
            set error to 'Accept the terms to continue'
          end
        " />
```

Serialization can normalize the handler to the following without changing its tokens or meaning:

```text
if accepted then navigate 'checkout' else set error to 'Accept the terms to continue' end
```

A completed block is self-delimiting. This example needs no separator after end, but needs one between the two initial assignments:

```text
set attempted to false;
set error to null;
try
  call settings.save with {name: name}
catch failure
  set error to failure.message
end
set attempted to true
```

The formatter uses indentation and line breaks for readability. It inserts semicolons after ordinary commands only where another statement follows in the same block. This is a grammar change within the unimplemented design proposal, not a claim of compatibility with a released protocol. Once shipped, v1 semantics remain fixed as specified in Section 16.

### Event modifiers and async ownership

`on-press` defaults to dropping duplicate invocations while running. `on-change.latest` supersedes its previous invocation. Exactly one handler body per element/event is allowed: on-change and on-change.latest together are an error. `.busy` is companion metadata, not a second handler. Unknown modifiers and busy metadata without a handler are errors. Latest can have a busy companion under the ordinary base spelling, e.g. on-change.latest plus on-change.busy.

```xml
<Column state="{query: '', results: [], searching: false}">
  <TextField model="query" on-change.busy="searching"
             on-change.latest="
               call catalog.search with {query: event.value} into response;
               set results to response.items
             " />
  <Progress show="searching" />
</Column>
```

The search example uses the triggering event value. Reading query instead intentionally reads current state at that execution point, including newer values after an await. event/locals are immutable snapshots. Latest blocks stale runtime continuation effects; it cannot undo host binding/service mutations that occurred inside a registered action.

`on-press.busy="saving"` requires an existing local boolean initialized false. The runtime sets it before handler execution, clears it after success/failure/cancellation, and flushes it before awaiting. A lexical scope may assign that field to only one handler owner; conflicting owners fail validation or mount before invocation when repetition makes ownership dynamic. Bind it in presentation expressions, but do not also set/toggle/model it. Latest replacement performs old cleanup before setting it for the new invocation, without publishing a transient idle frame.

Concurrency identity is logical element instance + event. Different handlers may interleave at awaits. Model assignment occurs before concurrency filtering of the explicit change handler. An ignored duplicate press performs no handler work and does not change busy.

Cancellation skips catch. Finally may perform synchronous local-state cleanup while its scope survives; no native calls, emits, host writes or awaits are allowed during cancellation cleanup. On destruction/reset, discard script cleanup writes and release native resources. A continuation generation token rejects stale results even if the underlying native operation ignores cancellation. Offscreen logical instances survive; destroyed instances do not. Hiding behind a pushed screen is not destruction.

A canceled write can still commit remotely. No automatic retry, detached task, timer or durable background script is provided. Native actions can perform their own service-level idempotency and error mapping. Uncaught interaction errors report through the host while retaining a coherent surface.

Errors contain code, safe message and optional JSON details. Codes include invalidArguments, unauthorized, unavailable, routeUnavailable, missingRef, timeout, expressionError, limitExceeded, closedSession and attachmentConflict. Parse/validation diagnostics include component path, source attribute and offset. Preserve attribute-to-source maps through XML entity decoding so errors refer to authored source rather than normalized text.

Revision 17 uses a retained Rust presentation tree and Taffy for shared layout,
with platform intrinsic text/control measurement and native views. Inert layout
wrappers may be absent from the physical hierarchy while retaining logical
identity. Host-controlled reset preserves control instances; source replacement
starts a new presentation lifetime. See [release validation](../testing/shared-renderer-release.md).

## 8. Native components, layout and editing

| Component | Native implementation direction | Primary interface |
| --- | --- | --- |
| `View` | `UIView`; at most one content child | Box styling, padding |
| `Row`, `Column` | Native containers with Rust-resolved frames | Gap, alignment, children |
| `Overlay` | Container with coincident children | Alignment; children paint in source order |
| `Scroll` | `UIScrollView` with one content subtree | Axis, scroll command |
| `Text` | `UILabel` | Text, semantic typography, wrapping |
| `Image` | `UIImageView` | Host-resolved source, fit, accessibility label |
| `Icon` | Platform symbol view | Validated portable name, semantic tint, explicit size, optional accessible label |
| `Pressable` | Accessible one-child touch target | Enabled, press event, label and hint |
| `Divider`, `Progress` | Native separator/activity indicator | Semantic appearance, accessible label |
| `Button` | `UIButton` | Title, enabled, press event |
| `TextField` | `UITextField` | String value, label, keyboard, content type, secure, change/submit |
| `TextArea` | `UITextView` | String value, label, change, measured height |
| `Toggle` | `UISwitch` plus adapter accessibility | Boolean value, label, change |
| `List` | `UICollectionView` and item templates | Items, keys, virtualization, empty content |

Portable `Icon.name` values are `search`, `heart`, `heart.fill`, `suitcase`,
`ski`, `gift`, `tag`, `news`, `shield`, `bell`, `menu`, `back`, `more`, `check`,
`star`, `circle`, and `person`. Authors size icons with `w-*`/`h-*` utilities
and tint them with semantic `text-*` tokens. An unlabeled decorative icon is
excluded from accessibility; a labeled icon is exposed as an image.

All controls support `enabled` where meaningful and accessibility properties. The `show` directive retains the node and state while hiding layout and accessibility; there is no parallel hidden prop. `TextField` and `TextArea` expose `focus` and `blur`; `Scroll` exposes a bounded `scrollTo` command. Only documented commands exist. Focus requires a visible, mounted, enabled target; otherwise return an error.

### Portable input and accessibility conventions

| Prop/event | Fixed meaning |
| --- | --- |
| label | Accessible control name; input adapters also provide a native visible label; Button defaults to title and Text to its content |
| accessibilityHint | Optional supplemental screen-reader instruction; not a replacement for label |
| keyboard | TextField/TextArea: default, email, number, decimal, phone; default is default; an input hint, not validation |
| contentType | TextField/TextArea: none, name, email, username, password, newPassword, oneTimeCode; default none; semantic autofill hint |
| secure | TextField boolean, default false; password/newPassword require secure=true; unsupported combinations such as secure multiline input fail |
| validationMessage | Optional string/null; nonempty means invalid; adapter associates and announces changed errors while the control is active, without duplicate announcements on rerender |
| change | TextField/TextArea payload `{value: string}` for committed text; Toggle payload `{value: boolean}` |
| submit | TextField payload `{value: string}` after pending composition commits; TextArea return inserts a newline and has no submit event in v1 |
| press | Button payload is an empty record |

Unknown semantic values fail validation. Platform adapters use the closest native keyboard/autofill behavior for these supported hints; scripts cannot supply native constants. Secure text is excluded from automatic native editing snapshots. Autofill commits follow the same change path as typing; programmatic patches do not. Canceled IME composition returns to committed text without a change event; committing emits the final value once. With model, the change assignment precedes submit dispatch.

```xml
<TextField label="Email" model="email" keyboard="email" contentType="email"
           on-submit="emit submitted with {email: event.value}" />
```

show=false or removal ends keyboard/accessibility focus, hides descendants from reading order, and lets the host/native focus system select the next visible target. Layout containers do not become extra accessible elements by default; preserve child source reading order with native RTL layout. The SDK supplies platform minimum touch sizing and native focus/pressed feedback without authored accessibility schemas.

Default sizing is content-hugging; text wraps to the available width. `fill` requests available width and height when the parent supplies finite bounds. `flex-1` shares remaining space along a Row/Column main axis, with equal weight among such siblings. It does not force growth on an unbounded scroll axis. `Scroll` and `List` require a finite viewport on their scrolling axis. Do not silently nest vertical scroll owners; integration should choose a native screen viewport or content-sized section.

### Android built-in image loading

Android Image now has a dependency-free default HTTP(S) bitmap loader and an
attachment-owned suspend loader interface. The renderer controls target sizing,
placeholder/error drawing, cancellation, generation checks and recycling. Session close
releases the active presentation; the logical session does not store image loaders or
bitmaps. Hosts can replace the default loader without giving it a View target. See
[the Android image guide](../../android/relo-views/IMAGES.md) for the exact API, limits and
migration from the earlier development-only direct-target resolver.

### Android flex and visual-system implementation

The Android View renderer now uses a bounded flex subset instead of LinearLayout
weights. Row/Column support direction/reverse, wrapping, grow/shrink/basis, cross-axis
and per-item alignment, main-axis distribution, wrapped-line distribution, independent
horizontal/vertical gaps, and explicit item size constraints. Geometry and utility parsing
are Android-free in `relo-core/layout`; native measurement is isolated in
`relo-views/layout/FlexViewGroup`.

The exact implemented tokens, sizing rules, deliberate differences from browser flexbox,
and native theme recipes are documented in [the View renderer guide](../../android/relo-views/README.md).
That guide is the Android implementation inventory; broader aspirational tokens below
(such as margins and destructive button recipes) are not claims of implemented support.
The default theme uses semantic neutral surfaces and paired accent colors, informed by
[shadcn's token-based theming](https://ui.shadcn.com/docs/theming), with native 48dp actions,
outlined inputs, focus/disabled feedback and light/dark colors. Existing `primary` and
`secondary` foreground meanings remain compatible.

### Class-based styling and native theme integration

Class is the canonical styling surface. The earlier text-body/text-title/text-error aliases are replaced by font-body/font-title/text-danger; no duplicate aliases are introduced in v1. Do not also expose template typography/color/appearance properties. Semantic tokens define meaning; utilities apply those tokens; component styles define coordinated native control appearances. Use Row/Column/List for structural layout and keep content, enabled/selected state, validation, accessibility and keyboard semantics in props/directives.

```xml
<Column class="p-4 gap-3 bg-surface rounded-card">
  <Text bind-text="props.name" class="font-headline text-primary" />
  <Text bind-text="props.description" class="font-body text-secondary" />
  <Button title="Add to cart" class="button-prominent rounded-full"
          on-press="emit add with {id: props.id}" />
</Column>
```

Tokens resolve within the mounted native trait environment; never convert all colors/fonts to fixed wire values. Defaults work without a custom theme. A host overrides only what differs from its existing app.

| Class/token family | Meaning and baseline |
| --- | --- |
| text-primary, text-secondary | Main/supporting foreground; label and secondaryLabel |
| text-disabled | Host-selected disabled foreground; system tertiaryLabel baseline |
| bg-background, bg-surface | Screen/contained surface; systemBackground/secondarySystemBackground baseline |
| border-separator | One-point separator-colored border by convention |
| bg-accent, text-accent, text-on-accent | Interactive emphasis and its intentional foreground partner |
| text-danger, bg-danger, text-on-danger | Error/destructive role and filled-surface foreground partner |
| text-success, bg-success, text-on-success; text-warning | Positive actions/discounts and promotional emphasis |
| line-through | Strikethrough for old prices and other superseded text |
| bg-surface-disabled | Inactive control background, with a native default |
| font-large-title/title/headline/body/callout/caption/button | Complete typography recipe, not only font size |
| rounded-card/control/full | Host shape tokens; full is a capsule based on actual bounds |
| p-0..8, px-0..8, py-0..8, ps-0..8, pe-0..8, pt-0..8, pb-0..8 | Four-point base spacing scale; start/end are directional |
| m-0..8 and matching axis/edge forms, gap-0..8 | Parent-applied margins and inter-child gaps |
| items-start/center/end/stretch, justify-start/center/end/between | Native stack alignment/distribution |
| flex-1, fill | Bounded native sizing described above |
| button-prominent/plain/destructive, input-outlined | Typed native component styles |

Typography uses font-* to avoid ambiguity with foreground text-* classes. Exact host token dictionaries use suffix names: colors["primary"], colors["surface"], typography["body"], radii["card"]. These dictionaries have system defaults. Spacing indices may be globally overridden. Per-control style configuration supplies native defaults for input padding, focus indication and minimum touch sizing. Utilities such as px-2 on Text may require an inset adapter/wrapper; they are not silently ignored because UILabel lacks an inset property.

Default accent/on-accent and danger/on-danger are paired host theme values. Do not infer that white contrasts with every brand. A host changing a filled accent/danger surface must provide or verify its contrast partner. System/default pairs must be checked across supported traits; token names alone do not guarantee contrast.

Proposed host adapter example, using existing app assets and fonts:

```swift
import UIKit
import ReloUI

let runtime = ReloUI()
runtime.theme = .system.overriding { theme in
    theme.colors["primary"] = .label
    theme.colors["secondary"] = .secondaryLabel
    theme.colors["background"] = .systemGroupedBackground
    theme.colors["surface"] = .secondarySystemGroupedBackground
    theme.colors["accent"] = UIColor(named: "Brand")!
    theme.colors["on-accent"] = UIColor(named: "OnBrand")!
    theme.typography["body"] = .custom(
        font: UIFont(name: "AppSans-Regular", size: 17)!, relativeTo: .body
    )
    theme.typography["headline"] = .custom(
        font: UIFont(name: "AppSans-Semibold", size: 17)!, relativeTo: .headline
    )
    theme.radii["card"] = 16
    theme.radii["control"] = 12
    theme.buttons["prominent"] = ButtonAppearance(
        foreground: .token("on-accent"), background: .token("accent"),
        typography: .token("button"), cornerRadius: .token("control")
    )
    theme.buttons["prominent"].disabled = ButtonStateAppearance(
        foreground: .token("disabled"), background: .token("surface-disabled")
    )
}
```

The app supplies those bundled assets/fonts; force unwraps assume build-time asset validation. Typography.custom also supports an explicit fallback font and Bold Text weight policy; without overrides it uses the corresponding system style when the custom font cannot be provided. The native implementation scales custom base fonts using UIFontMetrics relative to the declared text style and mounted traits. Recipes may include tracking and additional paragraph spacing, but not a fixed line box that clips scaled glyphs. Truncation/maxLines remains a content-layout prop, not part of a font token. [Apple UIFontMetrics](https://developer.apple.com/documentation/uikit/uifontmetrics)

Dynamic UIColor values remain dynamic. Refresh layer-backed CGColor values on relevant trait changes. Theme/trait updates invalidate only resolved styles and measurements, preserving component identity and input state. Runtime theme is the default for newly created sessions; `try session.updateTheme(theme)` updates an existing session after staging and validation, with the same preparation-failure guarantee as data updates. This is distinct from registration snapshots. [Apple semantic colors](https://developer.apple.com/documentation/uikit/ui-element-colors)

Host-defined namespaced tokens extend the same scheme:

```swift
runtime.theme = runtime.theme.overriding { theme in
    theme.colors["loyalty.surface"] = AppColors.loyaltyBackground
    theme.colors["loyalty.foreground"] = AppColors.loyaltyForeground
    theme.typography["loyalty.balance"] = AppTypography.pointsBalance
}
```

```xml
<Column class="bg-loyalty.surface p-4 rounded-card">
  <Text bind-text="props.formattedPoints"
        class="font-loyalty.balance text-loyalty.foreground" />
</Column>
```

AppColors/AppTypography in this fragment are existing host definitions, not SDK-provided symbols. Unknown static classes/tokens and component-inapplicable utilities fail preflight. Classes in dynamic bind-class values are validated when evaluated; a failure retains the last coherent style and reports a surface error. A failed initial evaluation uses the host fallback. Use fixed class strings where possible so compatibility is known before interaction. There are no arbitrary CSS values, remote fonts, selectors, inherited stylesheets or dynamic stylesheet evaluation in v1.

ReloCore stores token names and style plans, never UIColor/UIFont, Android Context or native theme objects. Platform modules resolve native values at attachment. Spacing/radii use points on iOS and dp on Android; typography follows native scaling (sp/font scale on Android). SDK defaults provide platform-appropriate minimum touch sizes. Geometry is calculated in logical units and rounded at native layout boundaries, not independently after each style utility.

Expand shorthand utilities in source order. Resolve start/end to physical edges using the current layout direction before comparing assignments; the last utility targeting a physical edge wins. For example, `px-2 ps-4` gives start 16 and end 8 base units in either direction. Theme/direction changes recompute resolved edges without changing identity.

### Composition, precedence and control states

1. Native defaults provide a complete appearance.
2. One named component style supplies base properties and native-state recipes.
3. Ordinary utilities override individual base properties, regardless of where the component-style token appears.
4. Within ordinary utilities, the last applicable assignment wins, after shorthand expansion to physical/directional properties.
5. Active state recipes override base properties; explicit state utilities override the component-style recipe for the same state/property.

Multiple component-style tokens of the same control family on one element are errors. For overlaps, disabled takes priority over invalid, focused, then pressed; within one state bucket the last utility wins. State recipes only override properties they actually define. Platform-native interaction feedback fills unspecified behavior. This finite precedence replaces CSS specificity and important flags.

```xml
<TextField model="email" bind-validationMessage="emailError"
           class="input-outlined focused:border-accent invalid:border-danger" />
<Button title="Continue" bind-enabled="canContinue"
        class="button-prominent rounded-full disabled:bg-surface-disabled" />
```

State variants style actual adapter state; disabled:* never disables a control. Invalid derives from a nonempty validationMessage. Pressed/focused apply only to adapters supporting those states; unsupported variants are validation errors. Show/hide and enabled semantics remain outside classes. Light/dark selectors and relational selectors are deferred because native dynamic tokens cover normal appearance changes.

On a template component, invocation class styles its single rendered root by convention. Definition root base utilities apply first, invocation utilities later; explicitly supplied invocation component style replaces the root component style of the same family. Class does not reach internal descendants. If the root itself is another template component, forwarding follows its root chain. Export tone/size props and select internal classes when consumers need more control. Props named class or reserved directive names cannot be declared. Padding/radius wrapper effects must preserve native controller containment and accessibility.

SwiftUI hosts share the same underlying assets/font recipes. The RemoteView wrapper bridges supported environment values such as color scheme, Dynamic Type and layout direction into the UIKit renderer. It does not infer arbitrary SwiftUI font modifiers, ButtonStyle implementations or custom environment keys. Existing native and remote sections should read a common app token source:

```swift
Text("Account")
    .font(.custom("AppSans-Semibold", size: 17, relativeTo: .headline))
    .foregroundStyle(Color(uiColor: AppColors.primaryText))
RemoteView(session: model.session)
```

Custom view/controller adapters receive the session theme and current traits through their adapter context; hosted SwiftUI components receive the same semantic theme through the hosting adapter. They apply supported properties or declare incompatibility, rather than ignoring classes. Existing app components can keep their internal rendering while adapting tokens at their boundary. [Apple custom font scaling](https://developer.apple.com/documentation/swiftui/font/custom%28_%3Asize%3Arelativeto%3A%29)

Defaults respect Dynamic Type, RTL, dark mode and Reduce Motion. Content-based heights and multiline text prevent clipping; use native custom components for more elaborate accessibility layout changes until additional layout primitives are justified. Labels/keyboard semantics remain explicit props. Localized content comes from host/server data; no translation language is introduced. Validate actual controls across accessibility text sizes, not only default-size screenshots. [Apple Dynamic Type guidance](https://developer.apple.com/videos/play/wwdc2024/10074/)

Native adapters compare before setting control values. A programmatic patch does not emit a user-change event. Text input adapters preserve selection and do not overwrite active marked text. UIKit represents provisional input through `markedTextRange`; overwriting that input can interrupt composition. [Apple UITextInput](https://developer.apple.com/documentation/uikit/uitextinput/markedtextrange)

During marked-text composition, defer conflicting external value patches. On composition commit, user text wins and emits a committed `change`; the owner can explicitly reapply a different value afterward. Focused non-composing external replacements preserve/clamp selection where possible. Hosts requiring forceful replacement use an explicit reset, rather than relying on an incidental rerender.

Virtualized list item state is keyed independently of reused cells. Offscreen cells can release native views while item local state remains for items still in the list. Rebinding a reused cell must remove old targets/delegates/tasks before installing the next item. Removing an item destroys its logical instance and tasks. Focused cells should remain mounted through editing; item removal intentionally ends editing. Scroll position belongs to the list node, not to a newly allocated cell.

## 9. Swift public surface and session lifetime

```swift
import ReloUI

// Proposed SDK usage; Document decoding is independent of fetching.
let document = try RemoteDocument.decode(responseData)
let runtime = ReloUI() // Built-in controls and system theme are automatic.
// Register only the host integrations this surface uses; see Sections 10–13.
runtime.navigation = navigator
let session = try runtime.session(document: document)
session.onEvent = { name, payload in
    // Root component events, on MainActor.
}
session.onError = { error in
    // Use the application's existing error presentation/diagnostics.
}
```

`ReloUI`, `RemoteSession`, registrations and renderers are main-actor isolated. `ReloUI()` installs the built-in controls, system theme, no host actions and no navigation adapter. Optional integrations are configured directly on it; there is no required public registry/context assembly. `runtime.theme` overrides the system theme when needed.

`runtime.session(document:)` validates and snapshots the configured registrations into a new session. Later runtime registrations affect new sessions only. Setup methods are nonthrowing and collect configuration diagnostics; duplicate/invalid registrations never overwrite earlier entries, and session creation rejects the invalid configuration. This applies consistently to actions, components, events, commands and bindings. Development diagnostics may report immediately. Event/command names are unique within their component registration; component/action/binding names are unique in their respective runtime namespaces. A session retains its snapshot and service references, so a locally constructed runtime need not outlive it. Internally a registry/context remains an implementation detail. `RemoteDocument.decode` does not need a UI actor. Expose compile/validate APIs for tests and tooling without requiring mounting.

A session must have at most one active renderer attachment; a second distinct attachment fails with attachmentConflict. SwiftUI view-value recreation must not recreate its session. The host retains the session for the destination/section lifetime, not for the lifetime of an individual `body` evaluation. `RemoteView`/`RemoteViewController` detach native content when removed; `session.close()` is idempotent and ends the logical surface. SwiftUI adapter dismantling alone does not close a host-retained session.

### Host operations and error delivery

```swift
try session.updateData(newData)          // Replace root data; preserve local state.
try session.reset(data: newData)         // Same source; reinitialize local state.
try session.replace(document: next)      // New source; reset after preparation succeeds.
try session.updateTheme(theme)          // Preserve local/native identity.
session.close()                         // Idempotent; also detaches any native content.
```

These main-actor methods are synchronous and throwing except close. Data arguments are JSON records using the same value representation as document.data; replace takes RemoteDocument and updateTheme takes the platform theme type used by runtime.theme. Closed sessions reject all update/attach operations with closedSession. Errors from throwing host methods go only to their caller, not also to onError. onEvent/onError are nonthrowing notifications; the host handles errors in its own work.

Callbacks run after the current dispatch/render commit, at a safe main-thread boundary. A callback may perform a synchronous throwing host update without reentering an incomplete render. Notifications generated by that update queue for a later turn; they do not recursively reenter the callback. Unexpected asynchronous render/interaction failures use onError. UIKit/SwiftUI wrappers refuse invalid attachment, report through session.onError, and allow the host to show fallback. Explicit Android attach throws; the Compose wrapper reports attachment failure through onError. No failed attachment steals an existing attachment.

### Logical lifetime and native lifetime

Create a session once, embed it, and close it when the destination permanently ends. Wrappers own detach; transient hiding is not closing. A session owns logical state, bindings and service tasks; its attachment owns native views/controllers, focus, delegates and attachment-local work. Registrations must not capture presentation owners strongly. Detach releases attachment resources, invalidates refs, and cancels attachment-local commands, without canceling ordinary service tasks or host subscriptions. Service results may update retained logical state while detached; reattachment renders the latest valid state. No native target may be retained by a suspended command after detach.

Host binding subscription callbacks may arrive from any thread; serialize them on the session executor before evaluation, ignore callbacks after close, and cancel subscriptions exactly once on close. Writes validate synchronously and leave the host value unchanged on rejection; host notifications generated by a write queue behind that segment. Invalid asynchronous binding values retain the last coherent render and report onError. Obtain the initial read and install the subscription without losing an intervening host change; the host adapter must supply a serialized read/subscribe boundary or replay its current value on subscription.

Navigation uses a stable host bridge with a current, weak/lifecycle-bound presentation owner. Rebind when native presentation is recreated and clear when its owner is destroyed. Without an available owner, navigation fails routeUnavailable; refs fail missingRef when detached. Do not queue presentation work for a future unrelated owner. close invalidates all generations, cancels subscriptions/tasks and releases service callbacks; stale work cannot revive the surface.

## 10. Registering an existing application service

The settings action adapts an existing service. No global service locator or transport replacement is required.

```swift
import Foundation
import ReloUI

struct SaveSettingsInput: Codable, Sendable {
    let name: String
    let notifications: Bool
}

struct SavedSettings: Codable, Sendable {
    let name: String
    let notifications: Bool
}

protocol SettingsService: Sendable {
    func save(name: String, notifications: Bool) async throws -> SavedSettings
}

@MainActor
func registerSettings(
    in runtime: ReloUI,
    service: any SettingsService
) {
    runtime.action("settings.save") { (input: SaveSettingsInput) async throws -> SavedSettings in
        let name = input.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.utf8.count <= 400 else {
            throw ActionError(code: "invalidArguments",
                              message: "Enter a name of at most 400 UTF-8 bytes.")
        }
        try Task.checkCancellation()
        do {
            let saved = try await service.save(
                name: name,
                notifications: input.notifications
            )
            try Task.checkCancellation()
            return saved
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // Production adapter maps auth/validation/network failures precisely.
            throw ActionError(code: "unavailable",
                              message: "Settings could not be saved. Try again.")
        }
    }
}
```

`action` registers the stable public name `settings.save`; input and output types are inferred from the closure signature. No capability ID or per-action version is authored. The runtime decodes input before invoking the closure and encodes the returned value afterward. An optional advanced overload supplies a call context with invocation ID, cancellation, diagnostic scope and a host-controlled timeout; simple bindings need no context argument. Neither form exposes the full app to the script. The app service may update its existing store when the save succeeds, even if the surface disappears before receiving the result. Avoid cyclic retention of the owning view controller by service or event closures.

For existing observable state, a proposed `runtime.bind("notificationPermission", read:subscribe:)` exposes `host.notificationPermission` read-only. A writable overload adds a synchronous validated `write` closure. `subscribe` receives a typed value listener and returns an idempotent cancellation closure, owned and invoked by the session on its executor. The closure is the cancellation token; no authored subscription type is required. An adapter replays current state on subscription or supplies an atomic read/subscribe boundary, as specified in Section 9. SwiftUI Observation, Combine, delegates, or an existing store can drive this adapter without becoming runtime dependencies.

## 11. UIKit integration and navigation

Navigation is a protocol receiving a statically named destination and a JSON payload. It may implement `supports(route:) -> Bool?` for preflight, defaulting to nil (unknown), without advertising a route list. `navigate` and `present` both call `open` with a presentation hint. `dismiss` calls `close`. Acceptance means that the host committed the navigation request, not that the destination has returned a value.

```swift
import UIKit
import ReloUI

@MainActor
final class SettingsNavigator: RemoteNavigation {
    weak var owner: UIViewController?
    func supports(route: String) -> Bool? { route == "privacy" }

    func open(_ request: NavigationRequest) async throws {
        guard request.route == "privacy", let owner else {
            throw ActionError(code: "routeUnavailable",
                              message: "This screen is unavailable.")
        }
        let destination = PrivacyViewController() // Existing application screen.
        switch request.presentation {
        case .push:
            guard let navigation = owner.navigationController else {
                throw ActionError(code: "routeUnavailable",
                                  message: "Navigation is unavailable.")
            }
            navigation.pushViewController(destination, animated: true)
        case .modal:
            guard owner.presentedViewController == nil else {
                throw ActionError(code: "routeUnavailable",
                                  message: "Another screen is already open.")
            }
            owner.present(destination, animated: true)
        }
    }

    func close() async throws {
        guard let owner else {
            throw ActionError(code: "routeUnavailable", message: "This screen is unavailable.")
        }
        if let navigation = owner.navigationController,
           navigation.topViewController === owner,
           navigation.viewControllers.count > 1 {
            navigation.popViewController(animated: true)
        } else if owner.presentingViewController != nil {
            owner.dismiss(animated: true)
        } else {
            throw ActionError(code: "routeUnavailable",
                              message: "This screen cannot be dismissed.")
        }
    }
}

@MainActor
final class AccountViewController: UIViewController {
    private let session: RemoteSession
    private let navigator: SettingsNavigator
    private var remoteChild: RemoteViewController?
    private let header = UILabel()

    init(document: RemoteDocument, service: any SettingsService) throws {
        let runtime = ReloUI()
        registerSettings(in: runtime, service: service)
        let navigator = SettingsNavigator()
        self.navigator = navigator
        runtime.navigation = navigator
        self.session = try runtime.session(document: document)
        super.init(nibName: nil, bundle: nil)
        navigator.owner = self
        session.onEvent = { [weak self] name, payload in
            guard name == "saved",
                  let saved = try? payload.decode(SavedSettings.self) else { return }
            self?.header.text = "Account: \(saved.name)"
        }
    }

    required init?(coder: NSCoder) { fatalError("Use init(document:service:)") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        header.text = "Account" // Existing native content remains native.
        header.font = .preferredFont(forTextStyle: .headline)
        header.adjustsFontForContentSizeCategory = true
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)

        let child = RemoteViewController(session: session, sizing: .content)
        remoteChild = child
        addChild(child)
        child.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(child.view)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            header.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            child.view.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            child.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            child.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            child.view.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor)
        ])
        child.didMove(toParent: self)
    }

    // Called by the owning coordinator when permanently removing this destination.
    // Do not call on every viewDidDisappear: a pushed Privacy screen hides this one.
    func closeRemoteSurface() {
        session.close()
    }
}
```

`sizing: .content` exposes a width-dependent content height and invalidates it when content or text size changes. Full-screen content uses `.viewport` and constraints on all four edges, with a `Scroll` or `List` root where appropriate. The compact example assumes the host has enough room; real account screens should put the section in their existing scroll layout and avoid competing scroll views.

A custom container must perform UIKit child-controller containment rather than add a controller's view alone. The same obligation applies to hosted SwiftUI custom components. Apple describes using hosting controllers wherever a UIKit view controller can be used. [Apple: Use SwiftUI with UIKit](https://developer.apple.com/videos/play/wwdc2022/10072/)

`SettingsNavigator` is deliberately specific to an existing destination. A production app with a coordinator should forward directly into that coordinator, including its own transition serialization, deep-link handling, and close behavior. The runtime never discovers a global topmost controller or constructs a second navigation stack.

## 12. SwiftUI integration

The SDK's `RemoteView` is a `UIViewControllerRepresentable` backed by the same renderer. Its coordinator retains the attachment; `updateUIViewController` updates host sizing/environment, not the component identity. `sizeThatFits` maps the proposed width to native measurement for content-sized sections. SwiftUI supports management of UIKit controllers through this representable protocol. [Apple UIViewControllerRepresentable](https://developer.apple.com/documentation/swiftui/uiviewcontrollerrepresentable)

An existing app keeps its own `NavigationStack` and route enum. This example adds an adapter to that router:

```swift
import SwiftUI
import ReloUI

enum AccountRoute: Hashable { case privacy }
enum AccountSheet: String, Identifiable {
    case privacy
    var id: String { rawValue }
}

@MainActor
final class AccountRouter: ObservableObject, RemoteNavigation {
    @Published var path: [AccountRoute] = []
    @Published var sheet: AccountSheet?
    func supports(route: String) -> Bool? { route == "privacy" }

    func open(_ request: NavigationRequest) async throws {
        guard request.route == "privacy" else {
            throw ActionError(code: "routeUnavailable", message: "Unknown screen.")
        }
        switch request.presentation {
        case .push: path.append(.privacy)
        case .modal:
            guard sheet == nil else {
                throw ActionError(code: "routeUnavailable", message: "A sheet is open.")
            }
            sheet = .privacy
        }
    }

    func close() async throws {
        // This surface is embedded in the root Account screen, which cannot close.
        // Give surfaces in pushed destinations their own destination-scoped adapter.
        throw ActionError(code: "routeUnavailable", message: "Account is the root screen.")
    }
}

@MainActor
final class AccountModel: ObservableObject {
    let session: RemoteSession

    init(document: RemoteDocument, service: any SettingsService,
         router: AccountRouter) throws {
        let runtime = ReloUI()
        registerSettings(in: runtime, service: service)
        runtime.navigation = router
        session = try runtime.session(document: document)
    }

    func close() { session.close() }
}

struct AccountScreen: View {
    @ObservedObject var model: AccountModel
    @ObservedObject var router: AccountRouter

    var body: some View {
        NavigationStack(path: $router.path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Your account").font(.largeTitle) // Existing SwiftUI content.
                    RemoteView(session: model.session, sizing: .content)
                        .frame(maxWidth: .infinity)
                    Text("App version 1.0").font(.footnote)
                }
            }
            .navigationDestination(for: AccountRoute.self) { route in
                switch route {
                case .privacy: ExistingPrivacyView()
                }
            }
            .sheet(item: $router.sheet) { _ in ExistingPrivacyView() }
        }
    }
}
```

The existing app composition root creates and retains `AccountRouter` and `AccountModel` once, after loading/validating the document, and passes them into `AccountScreen`. It closes the model when permanently ending that account surface, not on transient disappearance. If an existing app already has a NavigationStack above Account, omit the stack here and connect to that router instead. There is no requirement to wrap an existing app in a new stack.

SwiftUI custom component registration uses `runtime.swiftUIComponent("AccountBadge") { (props: BadgeProps) in ExistingBadge(name: props.name) }`. Props are inferred and decoded with the same attribute decoder as UIKit adapters. The SDK adapter owns a UIHostingController and updates its root content for prop changes while preserving controller identity. The ordinary app view is unchanged. [Apple UIHostingController](https://developer.apple.com/documentation/swiftui/uihostingcontroller)

```swift
struct BadgeProps: Decodable {
    let name: String
    let count: Int?
}
runtime.swiftUIComponent("Badge") { (props: BadgeProps) in
    ExistingBadge(name: props.name, count: props.count ?? 0)
}
```

No schema or field descriptors accompany this registration. Hosted SwiftUI/Compose registrations expose `.validate { props in ... }` for a pure optional domain check, the closure equivalent of the adapter’s validate hook. It defaults to no-op and runs before native updates. Registering a second validation closure for the same registration is a setup error; combine checks in one closure.

## 13. Custom native component example

The host supplies a factory and nonthrowing update with an inferred Decodable Props type. NativeViewAdapter and NativeControllerAdapter supply default measurement, box styling and no-op lifecycle hooks; override only what a native resource needs. Controller adapters preserve containment automatically; view adapters cannot masquerade as controller adapters. An optional pure `static func validate(_ props: Props) throws` defaults to no-op. The SDK decodes and validates every affected prop set before commit, including currently evaluated custom inputs, then applies nonthrowing updates. No public prepare/commit/rollback types are required. Control-specific styles require the corresponding native control adapter behavior; common box utilities work automatically.

This MapKit fragment defines a reusable component without exposing arbitrary MapKit methods:

```swift
import MapKit
import ReloUI

struct MapProps: Codable {
    let latitude: Double
    let longitude: Double
    let latitudeDelta: Double
    let longitudeDelta: Double
}
struct FitMapInput: Codable {
    let latitude: Double
    let longitude: Double
    let span: Double
}

@MainActor
final class MapAdapter: NativeViewAdapter {
    typealias Props = MapProps
    let view = MKMapView()
    private var lastProps: MapProps?

    static func validate(_ props: MapProps) throws {
        guard (-90...90).contains(props.latitude),
              (-180...180).contains(props.longitude),
              props.latitudeDelta > 0, props.latitudeDelta <= 180,
              props.longitudeDelta > 0, props.longitudeDelta <= 360 else {
            throw ActionError(code: "invalidArguments", message: "Invalid map region.")
        }
    }

    func update(_ props: MapProps) {
        // Implement Equatable or compare fields; unrelated renders must not reset pans.
        if let old = lastProps,
           old.latitude == props.latitude, old.longitude == props.longitude,
           old.latitudeDelta == props.latitudeDelta,
           old.longitudeDelta == props.longitudeDelta { return }
        lastProps = props
        view.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: props.latitude, longitude: props.longitude),
            span: MKCoordinateSpan(latitudeDelta: props.latitudeDelta,
                                   longitudeDelta: props.longitudeDelta)
        ), animated: false)
    }

    func fit(_ input: FitMapInput) throws {
        guard (-90...90).contains(input.latitude),
              (-180...180).contains(input.longitude),
              input.span > 0, input.span <= 180 else {
            throw ActionError(code: "invalidArguments", message: "Invalid map region.")
        }
        view.setRegion(MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: input.latitude, longitude: input.longitude),
            span: MKCoordinateSpan(latitudeDelta: input.span, longitudeDelta: input.span)
        ), animated: true)
    }

    func dismantle() { view.delegate = nil }
}

// During runtime setup; adapter and Props types are inferred from the factory.
let map = runtime.component("Map") {
    MapAdapter()
}
map.command("fit") { (adapter: MapAdapter, input: FitMapInput) in
    try adapter.fit(input)
}
```

Native event names are declared once on the registration; payloads remain JSON values. The SDK supplies an attachment-scoped emitter through adapter context, invalidated on detach/reuse. Emitting an undeclared event reports a diagnostic and does not dispatch it.

```swift
let rating = runtime.component("Rating") { RatingAdapter() }
rating.event("change")
// RatingAdapter uses its context emitter to send change with {value: 4}.
```

```xml
<Rating model="rating" />
```

There is no separate event payload schema or model descriptor. The registration’s change name establishes the output; ordinary props decoding verifies value support. Duplicate event names follow the setup error policy in Section 9. The same `.event(...)` registration method is used for hosted SwiftUI and Compose components.

Templates use the stable registered name directly; preflight derives the Map and fit dependencies:

```xml
<Overlay class="fill">
  <Map ref="map" bind-latitude="props.latitude" bind-longitude="props.longitude"
       latitudeDelta="0.1" longitudeDelta="0.1" class="fill" />
  <Button title="Recenter"
          on-press="call refs.map.fit with {latitude: props.latitude, longitude: props.longitude, span: 0.1}" />
</Overlay>
```

The core adapter supplies sizing for an explicitly constrained view; Map requires a finite viewport. The `fit` call finishes when the region request is accepted, not at animation completion. Region props are controlled inputs when they change; an imperative fit remains until a later changed prop overrides it. The adapter must not reapply unchanged props on every render.

A future selection event is added through a declared registration event and the adapter's emitter, forwarding JSON IDs from `MKMapViewDelegate`. It is not inferred from every delegate callback. Keep continuous pan/animation data native; emit semantic changes when useful. Refs never cross template component boundaries and become invalid when their target is unmounted.

## 14. Go server example

The server can use any stack. It needs no ReloUI code generator: serialize the envelope with `encoding/json` and load a static template. This complete standard-library example serves the settings document and a demo persistence endpoint. Save it as `main.go` with the Section 4 template in `settings.xml`, then run `go run main.go`.

```go
package main

import (
    "crypto/sha256"
    _ "embed"
    "encoding/json"
    "fmt"
    "io"
    "log"
    "net/http"
    "strings"
    "sync"
    "time"
)

//go:embed settings.xml
var settingsSource string

type Settings struct {
    Name          string `json:"name"`
    Notifications bool   `json:"notifications"`
}

type Document struct {
    Data   map[string]any `json:"data"`
    Source string         `json:"source"`
}

var store = struct {
    sync.Mutex
    value Settings
}{value: Settings{Name: "Scott", Notifications: true}}

func writeJSON(w http.ResponseWriter, status int, value any) {
    body, err := json.Marshal(value)
    if err != nil {
        http.Error(w, "encoding failure", http.StatusInternalServerError)
        return
    }
    w.Header().Set("Content-Type", "application/json")
    w.Header().Set("Cache-Control", "no-store")
    w.WriteHeader(status)
    _, _ = w.Write(body)
}

func serveUI(w http.ResponseWriter, r *http.Request) {
    if r.Method != http.MethodGet {
        w.Header().Set("Allow", "GET")
        http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
        return
    }
    store.Lock()
    current := store.value
    store.Unlock()
    document := Document{
        Source: settingsSource,
        Data: map[string]any{
            "name": current.Name,
            "notifications": current.Notifications,
        },
    }
    body, err := json.Marshal(document)
    if err != nil {
        http.Error(w, "encoding failure", http.StatusInternalServerError)
        return
    }
    // Hash source and data together; no authored revision is needed.
    tag := fmt.Sprintf("\"%x\"", sha256.Sum256(body))
    w.Header().Set("Content-Type", "application/json")
    w.Header().Set("Cache-Control", "private, no-cache")
    w.Header().Set("ETag", tag)
    if r.Header.Get("If-None-Match") == tag {
        w.WriteHeader(http.StatusNotModified)
        return
    }
    _, _ = w.Write(body)
}

func saveSettings(w http.ResponseWriter, r *http.Request) {
    if r.Method != http.MethodPost {
        w.Header().Set("Allow", "POST")
        http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
        return
    }
    r.Body = http.MaxBytesReader(w, r.Body, 16<<10)
    decoder := json.NewDecoder(r.Body)
    decoder.DisallowUnknownFields()
    // Pointers detect omitted required fields, including false vs. missing.
    var input struct {
        Name          *string `json:"name"`
        Notifications *bool   `json:"notifications"`
    }
    if err := decoder.Decode(&input); err != nil {
        writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalidJSON"})
        return
    }
    var extra any
    if err := decoder.Decode(&extra); err != io.EOF {
        writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalidJSON"})
        return
    }
    if input.Name == nil || input.Notifications == nil {
        writeJSON(w, http.StatusBadRequest, map[string]string{"error": "missingFields"})
        return
    }
    name := strings.TrimSpace(*input.Name)
    if name == "" || len(name) > 400 {
        writeJSON(w, http.StatusBadRequest, map[string]string{"error": "invalidName"})
        return
    }
    saved := Settings{Name: name, Notifications: *input.Notifications}
    store.Lock()
    store.value = saved
    store.Unlock()
    writeJSON(w, http.StatusOK, saved)
}

func main() {
    mux := http.NewServeMux()
    mux.HandleFunc("/ui/settings", serveUI)
    mux.HandleFunc("/api/settings", saveSettings)
    server := &http.Server{
        Addr: "127.0.0.1:8080", Handler: mux,
        ReadHeaderTimeout: 5 * time.Second,
        ReadTimeout: 10 * time.Second,
        WriteTimeout: 10 * time.Second,
        IdleTimeout: 60 * time.Second,
    }
    log.Fatal(server.ListenAndServe())
}
```

This is a single-user loopback demo with in-memory data, not a production account service. Production substitutes the application's existing authenticated per-user storage, TLS termination, error mapping and concurrency policy. The ETag comparison demonstrates one exact tag, not a complete HTTP conditional-header parser. Use normal server middleware for full weak/multiple-tag handling. Both examples cap the trimmed name at 400 UTF-8 bytes; the server remains authoritative for validation. A product may additionally enforce a user-facing grapheme-count limit in its native service.

Use `encoding/json` for data; never concatenate user data into XML/script source. A Go authoring helper can later validate and bundle source, but applications must remain able to emit this wire format without it.

## 15. Client transport and fallback

The host loads the document using its own authenticated session. The same host service can back `settings.save`; scripts do not construct URLs, headers, or credentials.

```swift
import Foundation
import ReloUI

struct HTTPSettingsService: SettingsService {
    let baseURL: URL
    let session: URLSession // Existing app-configured authenticated transport.

    func save(name: String, notifications: Bool) async throws -> SavedSettings {
        var request = URLRequest(url: baseURL.appendingPathComponent("api/settings"))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(
            SaveSettingsInput(name: name, notifications: notifications)
        )
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode) else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(SavedSettings.self, from: data)
    }
}

func loadSettingsDocument(baseURL: URL, session: URLSession) async throws -> RemoteDocument {
    var request = URLRequest(url: baseURL.appendingPathComponent("ui/settings"))
    request.setValue("application/json", forHTTPHeaderField: "Accept")
    // Simple example: explicitly fetch a body; no application-managed 304 path.
    request.cachePolicy = .reloadIgnoringLocalCacheData
    let (data, response) = try await session.data(for: request)
    guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
        throw URLError(.badServerResponse)
    }
    return try RemoteDocument.decode(data)
}
```

The loader needs no registry or feature headers. The client always validates the result against its runtime before mounting. For the first experiment, use `RemoteDocument(source:)` with bundled XML and skip networking entirely. The loopback Go server is intended for local development; devices and deployed apps need a reachable host and appropriate HTTPS configuration.

At the composition root: load → construct validated session → present Account. Keep one host-owned fallback independent of the downloaded document, preferably existing native content or a validated bundled document. With the throwing session/loader APIs, the host selects that fallback in catch. If a bundled fallback also fails validation, render a native error view; never recursively retry fallback documents.

| Failure | Required default |
| --- | --- |
| Initial fetch, parse, contract or dependency failure | Host fallback; no partial mount |
| Refresh/replacement decoding, validation or preparation failure | Retain current surface; throw to the host caller |
| Unexpected native commit failure | Report once; host selects independent fallback if the surface is unusable |
| Native action or navigation failure | Catchable handler error |
| Uncaught interaction failure | Host callback/diagnostics; keep coherent surface |
| Authored optional content absent | Its explicit template alternative |

`session.replace(document:)` validates and prepares the new document before resetting or detaching the current surface. The SDK stages native resources before swapping attachments; only successful preparation allows destruction of old state/tasks. The preservation guarantee covers decoding, validation and preparation failures. Unexpected native allocation/commit defects or arbitrary adapter side effects cannot be rolled back: report them and let the host select independent fallback. For explicit host methods, report by throwing; asynchronous failures use onError, without duplicate delivery. Never silently hide unknown controls or no-op unknown actions. General capability conditionals and subtree compatibility fallbacks are deferred. Ordinary `if` remains a data conditional, not a way to suppress preflight dependency checks.

Saving while offline produces an ordinary action error and preserves the draft. Offline mutation queues and retry deduplication are application-service concerns. The library does not automatically refetch the UI document after a successful save.

## 16. Compatibility, resource limits and distribution

Keep one protocol version: absent `format` means v1 forever; a future incompatible grammar explicitly opts into another format. SDK releases do not silently change v1 semantics. Representation caching uses ETag/content hashes. State preservation uses keys and session lifetime. Optional document ID/revision is for diagnosis only.

Native APIs use stable names without a version resolver. Newer registrations can add optional inputs while preserving old documents and output meaning. Documents using those new inputs may still fail on older clients that reject unknown props; format 1 does not imply every SDK has the same vocabulary. Publish additions in SDK release notes and test server documents against each supported registration set. No mandatory support-matrix service is required. Incompatible behavior gets a new public name, such as `settings.savePreferences`, with old and new names supported side by side when needed. Codable does not automatically make an added required input compatible. Swift type/method names are never automatically exposed through reflection; explicit registration names survive internal refactoring. Metadata generated for optional server selection cannot grant permission: every call still applies host checks.

The default path deliberately avoids capabilities endpoints, authored manifests and negotiation handshakes. A server can initially target known app releases and rely on clear fallback for unsupported clients. Applications with broad installed-version distributions can later use generated metadata for selection without changing template authorship.

The parser must reject DTDs and external entities and must not resolve external XML resources. Initial configurable limits: 1 MiB decoded document bytes, nesting depth 64, 10,000 parsed template nodes, 100,000 interpreter steps per event chain, 1,000 queued events per chain, and 10,000 items per List. These are starting bounds to benchmark, not measured performance promises. A host can tighten them; a document cannot raise them. Bound string/list allocations and native action timeouts as well as instruction counts.

Apply additional SDK-owned defaults across initial mount, updates, reset/replacement and scripts: at most 10,000 live logical instances per session (including offscreen items); value depth 64; potential rendered tree depth 128 (including component expansion and deepest-slot fills); 8 MiB of retained logical JSON values and queued payloads; 1 MiB per individual string or incoming action result; 64 pending invocations per session; and 100,000 expression/expansion work units per render preparation. Charge copies, collection traversal and structural equality by elements/bytes visited rather than as one instruction. Count event/locals and queued snapshots in the retained-value budget, even when storage shares memory. Native image decoding/cache has a separate bounded host-resolver policy.

Use a 100 ms active interpreter/preparation deadline per chain/update, excluding await time, checked between small bounded work units. Native graph-commit callbacks are outside this interpreter deadline; UIKit tracks their elapsed time separately so synchronous view patching cannot consume a later script statement's budget. Core preparation retains its own deadline and work limit. A native await has a default 30-second deadline; a host may tighten limits/timeouts and cannot raise them through a document. On expiry, invalidate the generation and return timeout/limitExceeded without waiting indefinitely for noncooperative work. Discard late results and promptly release runtime-owned captures; an independently running host service remains responsible for its own resource cleanup. Replacement preparation counts both old and candidate resources toward session budgets. These conservative starting defaults require device benchmarking; no extra user configuration is needed to start.

Cycles reachable from the rendered root in template instantiation are validation errors in v1. Event chains inherit a shared budget across emitted handlers, so a cycle cannot bypass limits by continually enqueueing new events. Exhaustion terminates that chain, emits a diagnostic, and preserves the last coherent rendered state.

Only registered actions/commands can access native services. Contexts can restrict them per surface. Image loading goes through a host resolver with its own URL/cache policy. Sensitive state and action payloads are not included in default logs or persisted by the runtime. A view ref is an opaque runtime target, never a serialized object pointer.

App Store distribution is an explicit feasibility constraint. Apple's current guideline 2.5.2 restricts downloaded code that introduces or changes app features/functionality. Using a constrained interpreter or describing content as templates is not an assurance of approval. Build a representative review prototype early and preserve a bundled-template/behavior deployment option while evaluating the actual product's use of remote behavior. This is a product validation gate, not a claim that the design has an exemption. [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)

## 17. Diagnostics and implementation checks

Expose structured diagnostics with optional document ID/revision (or computed source hash when absent), component path, template attribute/location, event name, error code, and duration. Include script source spans, but redact user values unless a host explicitly opts into local debugging. A development inspector should show evaluated props, declared state, missing registrations and native view identity. Keep diagnostics outside product UI.

The first meaningful acceptance suite should cover behaviors that are difficult to retrofit:

| Scenario | Required outcome |
| --- | --- |
| Omitted format/data and a bare rendered root | Fixed v1 semantics and empty data; no wrapper or manifest needed |
| Bare root versus UI containing the same root | Same initial scope, identity and event behavior; no wrapper view |
| UI with definitions and one invocation | Definitions do not render; invocation selects the root |
| Definition-only document, nested UI or multiple roots | Reject before mounting; never infer an entry component |
| Unused definition references unavailable Map | Syntax checked; unused native dependency does not block mounting |
| Reachable branch references unavailable Map | Fail before mounting even when branch is currently false |
| Router cannot preflight a destination | Mount with unknown support; rejected navigation remains catchable |
| Invalid replacement document | Existing session, draft and native views remain active |
| Same settings document in UIKit and SwiftUI | Same renderer and event semantics; no app-root change |
| Edit name, receive new initial props | Draft and keyboard remain intact |
| Push Privacy and return with native back gesture | Same settings session and local draft |
| Nested state scopes and isolated components | Outer local reads/writes work; shadowing and cross-component access fail |
| model plus latest change handler | Model updates first for every event; stale runtime continuations cannot apply results; host-service side effects remain host-owned |
| Busy handler success/error/cancel | Boolean follows invocation lifetime; duplicate ownership is rejected |
| XML-normalized multiline handlers | Keyword blocks and command separators retain identical tokenization across XML round trips |
| Nested if/try and sequential commands | Nearest matching end closes its block; missing command separators fail |
| Keywords inside strings and preserved newlines | String content stays literal; newlines never replace required semicolons |
| Dynamic theme/trait update | Colors and scaled typography refresh without losing draft or keyboard |
| Missing token or unsupported state class | Static error before mount, or coherent retained style on dynamic evaluation failure |
| Template invocation class override | Root styled predictably; descendants remain encapsulated |
| Rapid double Save | One in-flight action for that handler |
| Destroy surface during save | No late UI writes; service may still commit |
| Latest search returns out of order | Only current generation updates local results |
| Programmatic Toggle/TextField update | No synthetic user-change feedback loop |
| Input method composition and external refresh | Marked text and committed user input preserved |
| Reorder keyed list and reuse cells | Item state follows key; old delegates never fire into new items |
| Missing action, unknown built-in/template prop or invalid source | Validation error before mount; host fallback selected |
| Slot uses parent state | Reads caller scope; cannot read callee-private state |
| Event cycle or deeply nested source | Bounded error without hanging the UI |
| Dynamic Type/RTL/VoiceOver/dark mode | Usable native layout, reading order and labels |
| Logout and account switch | Old session/tasks/bindings closed; old cached props not reused |

Additional acceptance checks for the convention-based API:

| Scenario | Required outcome |
| --- | --- |
| Custom Int literal versus bound string | count="3" decodes; bind-count="'3'" fails without coercion |
| Synthesized/custom decoder, optional/null and unknown keys | Ordinary host types work; enumeration alone does not consume unknown props |
| Invalid custom props in inactive branch | Names checked preflight; actual props fail coherently only when evaluated |
| Duplicate fluent registration | Earlier entry preserved; session creation rejects setup without requiring try per registration |
| Invalid second adapter during update preparation | Entire old data/render stays active; neither adapter update runs |
| Two queued template change events | Each model assignment precedes its handler segment; event.value stays its own snapshot |
| Host callback updates data | No partial-render reentrancy or duplicate onError delivery |
| Detach during save and reattach | Old presentation resources released; logical result retained; refs unavailable while detached |
| Closed session update/attachment | Consistent closedSession error; repeated close remains harmless |
| Nested repetition and expensive value comparisons | Expansion/memory/time budgets terminate work before unbounded allocation |
| Swift/Kotlin expression fixtures | Identical number/key/Unicode/indexing/block-scope semantics |
| Invalid dynamic prop then valid update | Last coherent render retained; later valid update recovers |
| show=false on active editor | Keyboard/accessibility focus removed without losing committed model value |
| RTL utility overlap | Logical edges resolve consistently and preserve identity on direction changes |

Compile the attribute decoder against representative synthesized/custom Codable types and Kotlin serializers as an early implementation check; SDK-internal tests must prove literal-origin handling and unread-key rejection before shipping the API.

Run parser/interpreter unit tests without UIKit; adapter tests on iOS; and simulator/device integration tests for navigation, keyboard composition and accessibility. Measure mount latency, frame time, retained list state and cancellation cleanup on a representative older supported device before promising performance targets. A screenshot alone cannot validate editing or lifecycle behavior.

## 18. Implementation sequence

1. Build envelope decoding, source spans, XML contracts, core expressions and bundled-document mounting. Deliver Text, Column, Row, Button, Toggle and TextField with UIKit/SwiftUI embedding.
2. Add instance identity, local state, bindings, conditional content and prop reconciliation. Prove keyboard preservation before adding complex controls.
3. Add the small behavior interpreter, native action registry, cancellation generations and host navigation. Run the complete settings flow against the Go example.
4. Add template slots/events and the native view/controller adapter API. Implement Map and a hosted SwiftUI component to validate both extension paths.
5. Add List virtualization, the remaining primitives, accessibility/theme coverage, derived dependency validation and fallback delivery. This completes the planned v1 implementation; experimental builds must clearly document incomplete support and reject unsupported syntax.
6. Validate distribution feasibility, profiling, diagnostics and failure cases. Publish a minimal integration guide with bundled content first, then optional server loading.

Implement Android through the separate track in Section 20. Defer additional renderers beyond that plan, external component packages, runtime dynamic imports, general scoped slots, script functions/loops, HTTP scripting, state migrations and offline write queues until concrete applications demonstrate the need. The public extension boundary should make those future choices possible without making them prerequisites for mounting the first section.

## 19. Source notes and verification status

The protocol, syntax and SDK API in this document are original design proposals. Apple, Android and hyperscript references substantiate platform interoperability, text input behavior, distribution constraints and the async-language inspiration; they do not endorse or implement this library.

Apple/language references from the 6–7 September 2026 design discussions (retained here); Android references were checked for the 13 September revision and are linked beside the relevant Section 20 contracts:

- [Apple UIViewControllerRepresentable](https://developer.apple.com/documentation/swiftui/uiviewcontrollerrepresentable)
- [Apple UIHostingController](https://developer.apple.com/documentation/swiftui/uihostingcontroller)
- [Apple: Use SwiftUI with UIKit](https://developer.apple.com/videos/play/wwdc2022/10072/)
- [Apple UITextInput markedTextRange](https://developer.apple.com/documentation/uikit/uitextinput/markedtextrange)
- [Apple App Review Guidelines](https://developer.apple.com/app-store/review/guidelines/)
- [Alpine local data](https://alpinejs.dev/directives/data)
- [Alpine model binding](https://alpinejs.dev/directives/model)
- [Apple UIFontMetrics](https://developer.apple.com/documentation/uikit/uifontmetrics)
- [Apple semantic colors](https://developer.apple.com/documentation/uikit/ui-element-colors)
- [Apple Dynamic Type guidance](https://developer.apple.com/videos/play/wwdc2024/10074/)
- [Hyperscript async transparency](https://hyperscript.org/docs/async/)

Document verification (prior revision): examples are reviewed for shared names, event payloads, derived dependencies and state flow. XML examples are checked for XML well-formedness, and the representative envelope is checked as JSON. The environment does not have Go, Swift or an iOS SDK, so the Go example is not compiler-verified here, and the proposed Swift integration cannot be compiled until the library exists. Native layout, lifecycle and input semantics remain implementation acceptance tests, not completed runtime validation.


Revision 7 verification: document checks validate naming, section references and fenced XML/JSON well-formedness. Swift/Kotlin snippets specify the adopted APIs; they remain uncompiled SDK proposals. No runtime implementation or platform behavior is claimed as tested by this document edit.

Revision 8 source check: version recommendations were checked against official Android/Kotlin release documentation and tagged React Native 0.86/0.87 configuration on 13 September 2026. Dependency resolution and Android builds have not been run.

Revision 11 example verification: the Python-owned bundler passes twelve assembly tests, including bare roots, optional wrappers and invalid roots; both generated responses are rebuilt from unwrapped source files and retain UI around definitions plus their one invocation. XML/JSON and local documentation links are checked. Native Swift bindings remain proposed SDK code and are not compiler-verified.

## 20. Android integration: View system and Jetpack Compose

### Rendering and module boundary

Selected initial architecture: use one Android View renderer, with Jetpack Compose hosting that renderer through `AndroidView`. This gives both Android host styles the same reconciliation, input and event implementation. The evaluation below recommends this for the first release and identifies when a dedicated Compose renderer would justify its additional implementation. The similar UIKit/SwiftUI arrangement is precedent, not sufficient justification for the Android decision.

| Android artifact / conceptual module | Responsibility |
| --- | --- |
| `relo-core` / ReloCore | Kotlin document decoder, parser/interpreter, contracts, logical graph and state; no Activity, View, Compose or Android Context dependencies |
| `relo-views` / ReloViews | View adapters, measurement, RecyclerView lists, editing, accessibility and attachment lifecycle |
| `relo-compose` / ReloCompose | Compose host wrapper and registration of existing composable components; depends on relo-views |
| `relo-ui` / ReloUI | Convenience Android dependency for View hosting; Compose hosts additionally opt into relo-compose |

These are proposed artifact names; Maven group and Kotlin namespace must be chosen before publication. The recommended version baseline below covers minSdk and AndroidX/Kotlin/Compose; verify its resolved dependencies and consumer builds before publication. Android dependencies do not alter the top-level Swift package/product `ReloUI`. The Apple module graph is `ReloUIKit → ReloCore`, `ReloSwiftUI → ReloUIKit`, and `ReloUI → ReloUIKit + ReloSwiftUI`. Importing ReloUIKit alone must support View-controller hosting without requiring the SwiftUI wrapper.

Start with a Kotlin implementation of the portable semantics and shared language/behavior fixtures with Swift. This proposal does not assume that the Swift core can be consumed directly on Android or introduce Kotlin Multiplatform as an iOS dependency. Keep JSON numbers, string comparison, XML normalization, keys, errors and interpreter budgets identical; native rendering and typography need semantic parity rather than identical pixels. The Go server and settings template remain unchanged.

### Renderer alternatives: dedicated View and Compose implementations versus interop

**Recommendation: ship one View renderer with a supported Compose integration for the first Android release. Preserve a platform-independent rendering contract, and evaluate a dedicated Compose renderer when host requirements or measurements justify it.** This is a delivery and maintenance recommendation for Relo's embeddable, cross-host library; it is not a claim that Views are a better default for a new Android application.

Android's current migration guidance recommends rewriting custom Views in Compose where possible and restricting `AndroidView` wrappers to components without Compose support. It also documents supported hierarchy embedding and reuse callbacks. A permanent View-backed Relo surface therefore trades away some alignment with the recommended Compose-only direction. The reason to accept that tradeoff initially is Relo's requirement to support existing View screens and one consistent document contract across both host types. [Android: Views in Compose](https://developer.android.com/develop/ui/compose/migrate/interoperability-apis/views-in-compose)

**What the two options mean**

| Option | Implementation |
| --- | --- |
| **A. One View renderer plus interop** | `relo-core` prepares the logical graph; `relo-views` renders every built-in primitive. A Compose host embeds one `RemoteView` per mounted surface through `AndroidView`. Registered composables use `ComposeView` adapters inside that hierarchy. |
| **B. Dedicated View and Compose renderers** | Share the same core, language, state and event contracts. Implement one backend with Views/RecyclerView and another with composables/Compose lazy layouts. View hosts select the View backend; Compose hosts select the Compose backend. Opposite-toolkit custom components still require interop. |

Option B does not require two parsers, interpreters or business-state stores. It does require two mappings from the logical graph to native identity, measurement, controls, editing, focus, lists, semantics and cleanup. Compose handles its own UI reconciliation, but it does not replace Relo's template expansion, logical keys, validation or session semantics.

**Pros and cons for Relo**

| Concern | A. View renderer plus interop | B. Dedicated renderers |
| --- | --- | --- |
| Delivery and maintenance | One implementation of each primitive and its fixes. The Compose wrapper still needs substantive lifecycle and integration work. | Native integration in both toolkits, with a larger implementation and regression surface. Shared core tests reduce duplication; they cannot establish native behavior parity. |
| Existing View hosts | Direct embedding, existing View components and optional Compose dependencies. | Equally direct View integration if module dependencies remain separate. A Compose-only consumer could avoid Relo's View backend and its AppCompat/RecyclerView dependencies. |
| Compose layout and styling | The outer modifier controls the embedded surface. Internal Views require explicit Relo token/environment mapping; arbitrary Compose modifiers do not style individual remote nodes. | Remote primitives can participate directly in Compose layout, theme and animation APIs. Portable XML styles still need translation; a native backend does not automatically expose every host modifier or composition local to a document. |
| Controls and input | Both host styles use the same EditText/control adapters, reducing divergence in event timing, selection and IME patches. Cross-boundary focus and keyboard behavior still require testing. | Compose hosts get Compose controls and focus behavior. Both implementations must satisfy the same committed-text, composing-input, autofill, secure-field and event-suppression contracts. Toolkit defaults may differ. |
| Lists and scrolling | One RecyclerView implementation and keyed state policy. Embedding it in Compose scrolling parents adds integration constraints. | Compose hosts get lazy layouts and Compose scroll coordination directly. Stable keys, offscreen logical state and editor restoration must be implemented and verified for both list systems. |
| Custom components | View components are direct. A Compose host containing a registered composable follows Compose → AndroidView → View renderer → ComposeView, adding lifecycle/environment boundaries. | Same-toolkit components are direct. Mixed registrations still need adapters and explicit capability checks; two renderers do not eliminate interop. |
| Accessibility and tests | One built-in View accessibility implementation, plus mixed-tree reading order and focus checks. Tests combine View and Compose tools. | Direct Compose semantics and Compose test selectors for Compose primitives, but two accessibility implementations to validate against the same requirements. |
| Performance | Avoids maintaining two backends; a single surface wrapper is different from wrapping every primitive. Mixed component trees can add measurement and composition work. | Removes the outer View bridge for Compose primitives and may suit Compose-heavy content better. Recomposition, allocations and layout still require tuning. Neither option is universally faster or smaller without measurement. |

Framework guidance supports these mechanisms, not a measured performance verdict for Relo. Compose documents stable lazy-list keys and controlling recomposition work; its semantics system supports accessibility and testing. Mixed applications can use Espresso and Compose test APIs together. [Compose performance practices](https://developer.android.com/develop/ui/compose/performance/bestpractices), [Compose semantics](https://developer.android.com/develop/ui/compose/accessibility/semantics), [Testing interoperability](https://developer.android.com/develop/ui/compose/testing/interoperability)

**Interop work that must be budgeted under option A**

Use one `AndroidView` for a remote surface, not a wrapper for every built-in node. Preserve the session across recomposition, update only changed environment inputs, and release attachments deterministically. Lazy-host reuse stays disabled until `onReset` can clear listeners, editing snapshots and attachment-local work without discarding the wrong logical state. Registered `ComposeView` components need an explicit composition lifetime and a deliberate theme/environment bridge; do not assume arbitrary host composition locals cross the intervening View hierarchy. [View reuse callbacks](https://developer.android.com/develop/ui/compose/migrate/interoperability-apis/views-in-compose), [ComposeView disposal](https://developer.android.com/develop/ui/compose/migrate/interoperability-apis/compose-in-views)

Prefer the existing single-scroll-owner rule and bounded List surfaces. If a host needs coordinated nested scrolling, validate that exact parent/child combination and its interop support; a native Compose parent does not make every embedded View a cooperating scroller. Include focus traversal, IME insets, TalkBack and large-text behavior at the boundary in acceptance tests. [Android scrolling interop](https://developer.android.com/develop/ui/compose/touch-input/scroll/nested-scroll-modifiers)

**How to keep a second renderer feasible**

Keep evaluated node identity, validated props, semantic events/commands and logical state in core. Keep View objects, Compose state holders and toolkit-specific layout/editing snapshots in attachments. Expose coherent prepared updates to a backend; do not make the shared contract a sequence of View mutations. Avoid building a general renderer plugin system before a second backend exists.

A future Compose backend should consume prepared state and send user events to the session. It must not run the interpreter, start service actions or mutate logical state as a side effect of executing a composable body. Compose effects have composition lifetimes; session-owned work must retain Relo's lifetime and cancellation rules when a surface leaves composition. [Compose side effects](https://developer.android.com/develop/ui/compose/side-effects)

Keep renderer selection host-owned and fixed for an attachment; do not add a server-selected renderer flag. Both backends must accept the same portable documents and report unsupported registrations before commit. If option B is adopted, separate the current Compose-on-View bridge from the native Compose backend so that the latter need not depend on `relo-views`. Preserve the existing host APIs where their contracts permit it, and test any changed native editing/identity behavior explicitly.

**Decision checkpoint**

After the first settings slice, evaluate both a View host and a Compose host, including a form with active IME input, a keyed list with editing/reordering, and a list containing registered composables. Measure first display, update latency, scrolling frame timing, allocations and retained memory in release builds on the same physical devices, including an older low-memory device. Define workload sizes and acceptance budgets before interpreting results; an emulator smoke app does not establish renderer performance. Android's Macrobenchmark tooling can measure user-visible app interactions. [Macrobenchmark](https://developer.android.com/topic/performance/benchmarking/macrobenchmark-overview)

Commission a focused native Compose prototype if an intended host requires internal Compose layout/animation integration that the bridge cannot provide, if Compose-heavy component trees repeatedly miss agreed budgets after targeted interop fixes, or if both native backends become an explicit product requirement with maintenance capacity. Compare identical documents and behavior tests, and adopt the second renderer only after it demonstrates the needed benefit. If the first customers are predominantly Compose-only and deep Compose integration is mandatory, revisit the recommendation before completing the View renderer. Otherwise, duplicating native rendering now would delay proving Relo's shared semantics without an established host benefit.

This evaluation is based on the specified requirements and official framework documentation checked on 13 September 2026. No comparative Relo renderer benchmark has been run; the current project contains toolchain scaffolding rather than either completed renderer.

### Recommended Android version baseline

Recommendation date: 13 September 2026. Use **Android 7.0 / API 24 as minSdk for both View and Compose artifacts**. Keep development tooling modern while avoiding unnecessary dependency upgrades in existing host apps. The concrete versions below are a proposed initial compatibility baseline, not a claim that Relo artifacts have been built or tested against them.

React Native is a useful reference: its tagged 0.86.0 configuration uses minSdk 24, compileSdk/targetSdk 36, AGP 8.12.0 and Kotlin 2.1.20. Its 0.87.0 configuration keeps minSdk 24 and targetSdk 36 while moving compileSdk to 37, AGP to 9.2.1 and Kotlin to 2.2.0. This demonstrates that device coverage and toolchain modernization are separate decisions. Relo does not inherit React Native’s native-code, NDK or JavaScript tooling requirements. [React Native 0.86 configuration](https://raw.githubusercontent.com/react/react-native/v0.86.0/packages/react-native/gradle/libs.versions.toml), [React Native 0.87 configuration](https://raw.githubusercontent.com/react/react-native/v0.87.0/packages/react-native/gradle/libs.versions.toml)

| Device minimum option | Recommendation for Relo |
| --- | --- |
| API 23 / Android 6.0 | Do not adopt initially. Adds another legacy platform to validate without a demonstrated audience requirement. |
| **API 24 / Android 7.0** | **Recommended.** Matches the checked React Native releases and leaves individual host apps free to require newer Android versions. |
| API 26 / Android 8.0 | Reasonable alternative if maintenance cost becomes significant; excludes Android 7.0/7.1 users. Relo has no currently specified feature requiring this increase. |
| API 28 / Android 9 or API 29 / Android 10 | Suitable for a host’s own audience policy, but unnecessarily restrictive as this reusable library’s initial floor. |

These are engineering tradeoffs, not measured market-share claims. Do not promise a coverage percentage without current audience data. Google points developers to Play Console Reach and devices for Android-version distributions by app and peer group; its public dashboard is not a current worldwide Android-version census. [Android distribution dashboard](https://developer.android.com/about/dashboards)

**Build and language versions**

| Setting | Initial baseline | Rationale / ownership |
| --- | --- | --- |
| minSdk | **24** | Device installation floor for Android artifacts; relo-core itself stays platform-independent. |
| compileSdk | **36** | Initial published library build and baseline sample; guard newer runtime APIs. Also test consumption by compileSdk 37 hosts. |
| targetSdk | **36 for baseline sample app** | The embedding application owns targetSdk. Add targetSdk 37 coverage in the modern sample configuration; do not impose a library manifest override. |
| Android Gradle Plugin | **8.11.1** | Baseline producer/consumer CI configuration; supports API 36 and is within Kotlin 2.2.21’s documented compatibility range. |
| Gradle wrapper | **8.13** | Required by the selected AGP line; pin in the Relo repository. |
| Build JDK | **17 LTS** | Baseline AGP runtime; current Android Studio may use a newer bundled JDK independently. |
| Java/Kotlin bytecode target | **11** | Conservative artifact target; match Java targetCompatibility and Kotlin jvmTarget. A JDK 17 build does not require Java 17 bytecode. |
| Kotlin / KGP | **2.2.21** | Stable bug-fix baseline in the same language generation as React Native 0.87; do not require Kotlin 2.3/2.4 metadata for the initial artifacts. |
| Compose compiler plugin | **2.2.21** | Match the Kotlin compiler version; it is not versioned with Compose UI. Only Compose-producing modules apply it. |
| Kotlin serialization plugin | **2.2.21 where used** | Match Kotlin; use ordinary serializers for host types without a Relo code generator. |
| SDK Build Tools | **AGP default (35.0.0 for this baseline)** | Let AGP select the supported version; compileSdk and Build Tools need not have matching numbers. |
| Android Studio | **Stable release supporting the selected AGP; baseline Narwhal 2025.1.1 or newer compatible IDE** | An IDE recommendation, not a dependency of the published library. |
| NDK / CMake | **Not required** | Initial implementation is Kotlin and platform widgets; do not add native binaries solely to mirror React Native. |

The AGP 8.11 compatibility table specifies API 36, Gradle 8.13, JDK 17 and default Build Tools 35.0.0. Kotlin documents KGP 2.2.20–2.2.21 with AGP through 8.11.1 and Gradle through 8.14. This is why the baseline uses that particular pair rather than independently selecting plugin versions. Newer toolchains may consume the AAR; validate them separately. [AGP 8.11](https://developer.android.com/build/releases/agp-8-11-0-release-notes), [Kotlin Gradle compatibility](https://kotlinlang.org/docs/gradle-configure-project.html), [Android Studio/AGP support](https://developer.android.com/build/releases/about-agp)

**Runtime dependencies**

Pin these in Relo’s version catalog and baseline tests. They are deliberately conservative stable versions, not a list of the newest releases. Publish ordinary dependency requirements, avoiding enforced platforms or strict pins that prevent host apps from selecting compatible newer versions. Audit the actual resolved AAR metadata, minSdk and Kotlin metadata before claiming compatibility.

| Library family | Baseline | Where it belongs |
| --- | --- | --- |
| AndroidX Core / Core KTX | **1.17.0** | Native View utilities. [Release notes](https://developer.android.com/jetpack/androidx/releases/core#1.17.0) |
| AppCompat | **1.7.1** | Compatible View controls and themed contexts; does not require replacing the host’s Activity. [Release notes](https://developer.android.com/jetpack/androidx/releases/appcompat#1.7.1) |
| RecyclerView | **1.4.0** | Virtualized List renderer. [Release notes](https://developer.android.com/jetpack/androidx/releases/recyclerview#1.4.0) |
| Lifecycle | **2.9.4** | Lifecycle runtime; ViewModel/Compose helpers only in modules or samples that use them. [Release notes](https://developer.android.com/jetpack/androidx/releases/lifecycle#2.9.4) |
| SavedState | **1.3.3** | View-tree owners and Compose integration; does not enable automatic Relo draft persistence. [Release notes](https://developer.android.com/jetpack/androidx/releases/savedstate#1.3.3) |
| Activity / Activity Compose | **1.11.0** | Host integration samples; only a direct SDK dependency if referenced by SDK code. [Release notes](https://developer.android.com/jetpack/androidx/releases/activity#1.11.0) |
| Fragment | **1.8.9** | Existing-Fragment integration sample; distinct from implementing a Fragment-backed custom component adapter. [Release notes](https://developer.android.com/jetpack/androidx/releases/fragment#1.8.9) |
| Compose UI / Runtime / Foundation | **1.9.5** | relo-compose and its tests only; the View-only dependency must not pull in Compose. [Compose stable releases](https://developer.android.com/jetpack/androidx/versions/stable-channel), [Compose UI 1.9.5](https://developer.android.com/jetpack/androidx/releases/compose-ui#1.9.5) |
| Compose Material 3 | **1.4.0**, sample-only | For the Account example’s MaterialTheme; Relo’s wrapper should not mandate Material. [Compose release table](https://developer.android.com/jetpack/androidx/releases/compose) |
| kotlinx.coroutines core / android | **1.10.2** | Core structured tasks; Android main dispatcher stays in Android modules. [Release notes](https://github.com/Kotlin/kotlinx.coroutines/releases/tag/1.10.2) |
| kotlinx.serialization core / json | **1.9.0** | Ordinary serializer integration and JSON values; supports the selected Kotlin 2.2 generation. [Release notes](https://github.com/Kotlin/kotlinx.serialization/releases/tag/v1.9.0) |
| Navigation, HTTP client, image loader, DI framework | **No mandatory version/dependency** | Host-owned integrations. Do not introduce an unrelated framework upgrade through Relo. |

Prefer stable Compose BOM alignment in host/sample apps. The exact baseline Compose library versions above are the compatibility target; the currently documented BOM **2026.08.00** belongs in the newer-toolchain test configuration, not the baseline. That BOM introduces Compose 1.12, compileSdk 37 and minimum AGP 9.1.2. Requiring it from a small embeddable wrapper would force existing AGP 8 hosts to migrate. The Compose compiler plugin always follows the host’s Kotlin compiler version, independently of the BOM. [Compose BOM](https://developer.android.com/develop/ui/compose/bom), [Compose August 2026 release](https://developer.android.com/blog/posts/what-s-new-in-the-jetpack-compose-august-26-release)

Small baseline library build example; plugin versions and wrapper are pinned centrally as above:

```kotlin
android {
    compileSdk = 36
    defaultConfig { minSdk = 24 }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
}
kotlin {
    jvmToolchain(17)
    compilerOptions {
        jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
    }
}
// The host/sample app, not this library, sets targetSdk.
```

**Compatibility and upgrade policy**

Maintain two consumer test configurations: the baseline above, and a modern AGP 9 configuration using compileSdk/targetSdk 37 and stable Compose BOM 2026.08.00 or its tested patch successor. AGP 9.2.1 with Gradle 9.4.1 and JDK 17 is a concrete modern candidate, also used as an AGP reference by React Native 0.87; follow that toolchain’s built-in Kotlin configuration and match its Compose plugin, rather than copying the AGP 8 Kotlin-plugin setup unchanged. Pin the resolved modern configuration when implementing its CI job. [AGP 9.2 compatibility](https://developer.android.com/build/releases/agp-9-2-0-release-notes)

Device tests cover API 24, 26, 29, 31, 33, 35, 36 and 37 before release; run the full interaction suite on API 24 and current Android, with focused IME/insets/back/lifecycle checks on intermediate versions. Keep API 24 and one older physical low-memory device in performance testing. Exercise both 32-bit ARM and 64-bit ARM where available; emulator x86_64 is useful but not a substitute for device input/accessibility tests. A Kotlin-only AAR should not introduce ABI restrictions.

Compile against the baseline, then test those published artifacts against upgraded hosts without rebuilding them using newer Kotlin metadata. Test R8 release builds as well as debug builds. Hosts may select newer dependency versions after validation; do not claim all future versions are automatically compatible. Refresh patch versions when fixes justify it, particularly input, accessibility, lifecycle or security fixes. Raise dependency/toolchain floors only for a needed capability or maintenance reason with release notes; raise minSdk only through an announced breaking release supported by audience evidence. These are initial recommendations to validate, not a promise to support obsolete dependency patches indefinitely.

### Public API and an existing View screen

Kotlin uses the same concepts: `ReloUI`, `RemoteDocument`, `RemoteSession`, registered actions, host bindings and host navigation. Parsing/validation can run off the UI thread. Session mutation and dispatch run on Android’s main thread; asynchronous actions are suspending functions and blocking service work uses an appropriate dispatcher. Each session has a supervised coroutine scope; one failed handler does not cancel unrelated handlers. Cancellation and latest-generation checks follow Section 7.

Proposed host fragments, assuming the app has already loaded the document and registered its existing service/navigation adapters:

```kotlin
// Proposed SDK API, executed on the main thread during destination setup.
val runtime = ReloUI()
registerSettings(runtime, existingSettingsService) // Host-written service adapter.
runtime.navigation = destinationNavigator          // Host-owned router bridge.
val session = runtime.session(document)
session.onEvent = { name, payload ->
    // Consume root events using the app's existing state/presentation.
}
session.onError = { error -> reportSurfaceError(error) }
```

```kotlin
// Inside an existing Fragment; accountModel retains its RemoteSession.
private var reloView: RemoteView? = null

override fun onViewCreated(view: View, savedInstanceState: Bundle?) {
    val container = view.findViewById<FrameLayout>(R.id.remote_section)
    val remote = RemoteView(requireContext())
    container.addView(remote, FrameLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.WRAP_CONTENT
    ))
    remote.attach(accountModel.session, viewLifecycleOwner, RemoteSizing.Content)
    reloView = remote
}

override fun onDestroyView() {
    reloView?.detach()
    reloView = null
    super.onDestroyView()
}
```

`RemoteView` is an SDK ViewGroup, not a Fragment or a replacement Activity. `attach` is idempotent for the same session/owner; attaching a closed session or one already attached elsewhere reports an error. Owner destruction detaches automatically; explicit detach is idempotent. The surrounding View tree provides lifecycle/saved-state owners; unsupported hosts receive an explicit integration error. A content-sized section measures height for a supplied width; viewport sizing requires bounded dimensions and is appropriate for a List/Scroll root. The host retains responsibility for window/IME insets and must not apply them twice.

### Jetpack Compose hosting

The SDK exposes `RemoteSurface(session, modifier, sizing)` from relo-compose. Its implementation uses `AndroidView`, creates a `RemoteView` in `factory`, performs idempotent attachment/environment updates in `update`, and detaches in `onRelease`. A session change releases the old attachment before acquiring the new one. It does not enable lazy-container view reuse until reset/rebinding semantics are implemented and tested. These callbacks are Android framework interoperability APIs; attachment behavior is Relo’s proposed contract. [Android: Views in Compose](https://developer.android.com/develop/ui/compose/migrate/interoperability-apis/views-in-compose)

```kotlin
@Composable
fun AccountScreen(model: AccountModel) {
    Column(Modifier.verticalScroll(rememberScrollState())) {
        Text("Your account", style = MaterialTheme.typography.headlineLarge)
        RemoteSurface(
            session = model.session,
            modifier = Modifier.fillMaxWidth(),
            sizing = RemoteSizing.Content
        )
        Text("App version 1.0")
    }
}
```

`AccountModel` is an existing destination-scoped holder, typically a ViewModel. Create the session once after loading and validating, outside recomposition. Recomposition must not refetch, reset state or resubscribe host bindings. `RemoteSurface` bridges density/font scale, layout direction and lifecycle; it receives a Relo theme explicitly when the host wants to map MaterialTheme values. Arbitrary Compose modifiers and composition locals do not automatically become template styles. A remote List uses a bounded viewport instead of nesting inside the outer vertical scroll shown here.

### Session retention, configuration changes and process death

A retained logical session must not own Views, Activities, Fragments, composition instances, or registration closures capturing those owners. View factories receive the current themed Context only at attachment/creation. Navigation registrations point to a stable host bridge whose current presentation owner is rebound by the host and cleared when that owner is destroyed. If no valid owner is available, navigation fails with `routeUnavailable`; it is not queued for an unrelated future screen.

A destination-scoped ViewModel may retain the logical session across configuration changes; its final cleanup closes the session. Android explicitly cautions against retaining lifecycle/UI objects in a ViewModel. This requires an Android session/attachment split, not simply retaining the entire renderer. [Android ViewModel](https://developer.android.com/topic/libraries/architecture/viewmodel)

| Transition | Relo behavior |
| --- | --- |
| Recomposition or ordinary prop/theme update | Preserve session and native identity; patch changed inputs |
| Screen temporarily covered/stopped | Keep logical draft and service tasks; gate new native user events on an active host lifecycle |
| Fragment view destroyed or Compose surface released | Dispose attachment resources/listeners/compositions; retain host-owned logical state; native refs become unavailable |
| Configuration recreation with retained destination | Build a new attachment with the new Context and render retained state; restore supported bounded native editing/scroll snapshots |
| Destination permanently removed / logout | Close session, cancel its scope/subscriptions and reject late continuation effects |
| Process death | No live session/tasks survive; host reloads a document and creates a new session |

Existing service tasks may complete into retained logical state while detached; their results render on reattachment. Calls on unavailable refs fail with `missingRef`. No detach cleanup may retain a native target through an in-flight command. Hiding/stopping is not destruction, but no registration may use a destroyed presentation owner. Focus and IME composition cannot be preserved as live objects across Activity recreation; restore committed text/selection where supported, with secure-field restrictions.

The initial Android policy retains logical drafts through configuration recreation and reloads a document after process death. No automatic arbitrary-state serialization or task/event replay is included. Products needing durable drafts use existing host storage to populate the new document’s data before creating its session; initial props initialize the restored local draft normally. Updating data on an already initialized session does not overwrite that draft. Sensitive fields remain subject to host storage policy and are excluded from SDK native snapshots. A ViewModel alone does not survive process death. [Android: Save UI states](https://developer.android.com/topic/libraries/architecture/saving-states)

### Native primitives and custom components

| Template family | Android direction / parity requirement |
| --- | --- |
| View, Row, Column, Overlay | Native ViewGroup measurement following the same bounded/content sizing rules |
| Text, Image, Divider, Progress | TextView, ImageView and native indicators; host-resolved images and semantic accessibility |
| Button, Toggle | Native/AppCompat or host-supplied controls with explicit press/change events and system touch behavior |
| TextField, TextArea | EditText-based adapters; semantic keyboard/autofill options, secure input, selection and IME composition |
| Scroll, List | A single scroll owner; RecyclerView virtualization with logical item state keyed independently of recycled holders |

Do not expose Android widget class names or raw inputType constants in the document. Map portable keyboard/content-type semantics in the renderer; unsupported authored values fail according to the adapter contract. Programmatic text/value patches suppress feedback events. Preserve composing spans during IME input and defer conflicting external patches as on iOS; emit committed text according to the shared change contract. Android’s input connection APIs expose composing regions that adapters must respect. [Android BaseInputConnection](https://developer.android.com/reference/android/view/inputmethod/BaseInputConnection)

Use dp for spacing/radii and platform-scaled typography using sp/font scale; Relo’s four-unit spacing baseline maps to four dp. Resolve tokens from the attached themed environment, support RTL and dark mode, and test TalkBack reading order, touch targets, large fonts, validation announcements and reduced animation preferences. A theme refresh must not recreate an input or lose its selection.

Custom View registrations follow the same inferred props and simple event/command registration conventions as iOS (Sections 5 and 13). The SDK supplies measurement and lifecycle defaults; adapter authors implement creation/update and override cleanup or validation only when needed. Staging and commit coordination stay inside the SDK. Factories receive attachment context; registrations retained by a session must not capture it. Register semantic events and commands only. A Fragment-backed component requires a separate containment adapter with explicit FragmentManager ownership and state-save rules; a View adapter must not silently transact Fragments.

Existing composable components register through `runtime.composeComponent(...)` with inferred props, `.event("change")` registrations when needed, and a composable content factory receiving props and an event emitter. An optional registration validate closure checks domain constraints before the SDK updates observable props; View adapters likewise separate pure validation from nonthrowing update. No separate payload schema is required. The adapter owns a ComposeView, keeps props in observable Compose state, and updates them without repeatedly calling setContent. The composition inherits a valid View-tree lifecycle and is disposed on attachment destruction; use `DisposeOnViewTreeLifecycleDestroyed` for lifecycle-bound hosts and explicit disposal when permanently releasing an adapter. Android documents this strategy for View-hosted compositions. [Android: Compose in Views](https://developer.android.com/develop/ui/compose/migrate/interoperability-apis/compose-in-views)

Disposing an offscreen custom composition must not discard Relo’s keyed model state. Native component-internal remember state needs an explicit preservation/reset policy; it is not automatically part of the Relo state record. Rebinding a recycled holder clears old emitters and cancels attachment-local work before new props/events are installed.

### Navigation, delivery and implementation track

Android uses the same static route names and JSON payloads. Map navigate/present/dismiss to the app’s existing navigation controller/router, destination stack or dialog/bottom-sheet policy. Presentation values are portable intent hints, not instructions to create an iOS-style push animation. Host Back/predictive-back behavior remains host-owned, and a back-stack return retains the destination session. Preflight supports(route) is advisory; actual navigation still checks current availability and authorization.

Use the app’s authenticated transport to decode the same envelope; preserve account/locale cache partitioning and fallback rules. Android actions must map service exceptions to safe ActionError values and propagate coroutine cancellation separately. Play distribution/policy review is a separate Android release check; the Apple-specific distribution discussion is not evidence of Android approval.

Android is the first implementation platform, developed on Linux. Initial scope includes ordinary View and Compose custom components; Fragment-backed custom component adapters are deferred. Existing Fragment hosts remain supported. See [Android development setup](../development/android.md) for the executable toolchain and implementation preparation.

Android delivery sequence: (1) validate the recommended minSdk/dependency baseline and port the shared parser/interpreter fixtures; (2) implement View primitives and mount the settings example in an existing Fragment; (3) prove session retention, cancellation and context release across rotation/back navigation; (4) add the Compose wrapper and one registered composable; (5) finish list reuse, IME/autofill, accessibility, theme and failure tests. Confirm Android release timing separately from the iOS v1 milestones.

Acceptance must include the same settings source in View and Compose hosts, recomposition without duplicate sessions, rotation during save without Activity leaks or duplicate calls, process-death reload with explicit draft policy, back navigation, two simultaneous attachment rejection, list reuse with composing input, and density/font/RTL changes. Run core fixtures without Android UI dependencies and instrumented tests for lifecycle, IME, accessibility and interoperability.

## 21. Remaining product decisions

- Android is the first implementation platform. Public release timing and publication coordinates remain product/release choices; `com.relo_ui` is the local Maven group and Kotlin namespace. The [release audit](../development/open-source-release.md) tracks Central namespace verification. Section 20 recommends the version baseline; implementation must validate the compatibility claims before release.
- Initial Android scope includes View and Compose registration. Fragment-backed custom components are deferred; ordinary Fragment hosting is included. A View adapter never silently manages Fragments.

- Multi-file source maps: define file/attribute span mapping for diagnostics; prefer release-scoped sidecars over increasing ordinary response size. The example records component origins only.
- Registered client-bundled template definitions: decide whether a separate runtime registration API is needed beyond compiling bundled documents. Keep duplicate-name rejection and avoid implicit remote/local overrides; self-contained downloaded documents need no such API.

## 22. Portable component primitives (revision 16)

The approved [Relo UI Components design](relo-ui-components-design.md) adds generic
primitives to core while copied library definitions and specialized services live
in `components/`. These are additive format-1 features; older clients reject
unsupported tags during preflight. The copy registry declares minimum core and
native support versions. iOS is the first Components implementation; Android
must use the same XML and portable geometry contracts.

`Theme tokens` accepts bounded colors (hex RGBA with light/dark variants), radii,
font sizes, and finite named recipes. It hosts one subtree. Tokens inherit into
filled slots and presentation content. Recipes expand before explicit invocation
utilities, so user overrides retain precedence. Dictionaries cannot contain CSS,
expressions, selectors, URLs, or executable code. Missing scoped tokens fail
preflight. `Direction value` scopes LTR/RTL. `Grid columns` (1–32) provides equal
tracks and measured rows. `aspect-square`, `aspect-video`, `overflow-hidden`,
opacity, underline, and reduced-motion-aware pulse/spin extend style utilities.

`Icon` retains portable named symbols and adds mutually exclusive `paths`, an
array of SVG path strings. Geometry mode supports M/L/H/V/C/S/Q/T/A/Z, relative
forms, bounded arc normalization, a four-number `viewBox`, stroke width, and
closed paint/cap/join/fill-rule enums. It accepts no SVG document, resource URL,
HTML, scripts, transforms, filters, fonts, or arbitrary attributes. Limits are
64 paths, 16 KiB input, 2,048 normalized segments, 32 KiB canonical geometry,
finite coordinates within ±4,096, and finite positive view-box dimensions.
Parsing completes in core before mounting. Native rendering consumes commands,
clips to the icon bounds, and never invokes a general SVG engine. Multiple paint
layers are XML composition, not broader SVG capability.

`Pressable` adds semantic role, selected/expanded state and selection `itemValue`.
`Checkable` hosts one subtree and supplies boolean/mixed value, checkbox/radio/
switch/toggle role, change and focus. `SelectionGroup` supplies controlled single/
multiple values, item membership and keyboard coordination. `Range` supplies one
or two ordered stepped numeric values with bounded min/max; `Meter` supplies
numeric or indeterminate progress. Editors add placeholder, editor-only
presentation and description while retaining native editing buffers. `Divider`
adds orientation and decorative semantics. `Image.load` reports completion with
`{success}`; renderer patches must not synthesize editing/change events.

`Popup` hosts one retained subtree with controlled `value`, modal/anchored/edge
mode, side, local anchor, label, description and dismissal policy. It emits
`change {value:false}` as a request; application state owns visibility. Native
presentation remains attachment-owned, using UIKit containment. `Gesture`
provides long press or drag phases and local translation, never arbitrary native
callbacks. `RichText` accepts bounded text runs with boolean emphasis/code flags
and optional https/mailto links; it emits link intent instead of opening URLs.

Template `model` forwards the controlled value before the change handler runs.
Invocation `bind-class` joins explicit root overrides. Both use existing lexical
scope and event boundaries; slot fills keep caller data/state, with callee theme.

Revision 16 also adds bounded list/record membership (`value in list`, `key in
record`), manual/automatic SelectionGroup activation, vertical Scroll follow-end,
keyed anchor restoration and scroll intent events, edge-based scroll commands,
and the three-child controlled `Split` layout (panel, handle, panel). Split uses
percentages constrained by min/max; drag, keyboard and accessible adjustment emit
controlled changes. Custom native containers explicitly opt into 1–64 children;
leaf registrations remain leaves. Core owns child identity/lifecycle; UIKit
adapters expose only the child host they lay out. OTP uses this to keep its slot
chrome in XML while one native buffer draws characters/caret above it.

Transparent `on-change="emit change with event"` template forwarding propagates
synchronously through controlled-value boundaries. Model assignment still
precedes explicit application handlers. This prevents older queued edits from
patching a newer native editing buffer. Other scripts retain ordinary task,
latest/busy, cancellation and action semantics. Failed render preparation retains the last valid graph. Script state remains
committed, following the Android baseline; a subsequent valid assignment can
recover the surface.


The completed revision-16 implementations use the same contracts on Android and
iOS. `SelectionGroup mode="focus"` coordinates roving focus without replacing
explicit item selection; `activate {value,label}` is its activation intent.
Grid orientation uses bounded `columns` to navigate calendar rows. Native controls
retain minimum touch targets while XML chrome can match compact reference sizes.

Common `semantics` is a closed set: none, heading, table, row, cell, columnHeader,
rowHeader. `Column semantics="table" columns` scopes equal tracks to descendant
Grid rows, including templates and fills. Renderers expose native table/cell and
header relationships. `Text target` resolves a local/immediate caller ref to an
editor label association; it does not resolve arbitrary native objects.
`Text live` accepts off/polite/assertive for announcements without focus changes.

`Popup mode="notification"` is nonmodal and passes outside touches through.
Vertical edge surfaces accept 1–8 strictly ascending fractional `detents` in
[0.1,1], a controlled zero-based `detent`, and `detentChange {value}`. Visibility
and detent events remain requests; the caller owns the state. Keyboard and
attachment lifecycle remain native presentation responsibilities.

`Scroll pageExtent="viewport"` requires horizontal paging and gives each page
exactly one viewport of width. These pages report logical indices in RTL;
ordinary scroll-coordinate commands retain physical coordinates. Scroll intent
includes `{offset,atEnd,content,viewport}` in logical points/dp. `Scrollbar` is a
controlled standalone geometry primitive with `axis`, value in [0,1], positive
`thumbFraction` <=1, and numeric change intent. XML connects it to Scroll using
metrics and `scrollTo`; there is no cross-view native scrollbar registration.

`View part` is an inert lower-case layout marker, at most 64 ASCII letters/digits/
hyphens. Child-hosting adapters can discover up to 64 matching visible platform
views through `nativeLayoutParts`; this exposes geometry without execution or
arbitrary native lookup. OTP uses markers to align characters with custom XML
slot layouts. Leaf registrations remain leaves. All renderer-created children
still belong to the attachment and are dismantled by it.


Revision 16 also permits bounded list concatenation with `+` (at most 1,024
result items), charged to the expression budget. This lets XML accumulate pending
notification dismissal IDs before an asynchronous reducer call. A local revision
check discards stale results, so simultaneous expirations remove the combined set
without restoring dismissed rows. This changes neither ordinary task scheduling
nor model-before-handler semantics.

Controlled `emit change` across a non-root template boundary also propagates
synchronously after its expression is evaluated, before the emitting script
continues. Other emissions retain the ordinary output queue. A changed model can
remove the emitting instance, in which case its remaining work is canceled by the
existing lifecycle rules. This prevents a completed reducer result from sitting
in an output queue while a newer request reads the old controlled value.


Document preparation additionally caps path icons at 16,384 normalized segments
and 512 KiB of combined source/canonical geometry across all instances, including
repeated cached geometry. Segment work is charged to the evaluation budget.
Exceeding these limits retains the previous graph; caches cannot bypass the
per-document rendering budget.


### Motion contract (11 October 2026)

The additive format-1 motion contract is defined in
[motion design](relo-ui-motion-design.md). Shared Rust is canonical for
motion grammar, settings and sampling; the native duplicate animation math is
legacy. UIKit and Android Views link `relo-motion` directly and have no solver
fallback. The motion bridge uses a fixed, native-owned numeric batch per attached
surface, outside document evaluation. Native code resolves colors/measurements,
paints values and applies real layout only for explicitly selected size/spacing.

`class`/`bind-class` support transition selectors, critically damped spring
presets/overrides, explicit tweens, transform utilities, enter/exit endpoints,
position projection, spin/pulse and motion environment variants. Pure boolean
ternaries are lazy, retain ordinary node identity, and have lower precedence than
existing expression operators. Session motion policy and optional inherited
`Theme.motion` support system/reduced/off; restrictions cannot be relaxed by a
nested theme. Props and accessibility remain logically current during motion.
Reset/replace and detach discard presentation history; failed updates do not.

All existing document envelopes and architecture targets remain unchanged.
Motion is the production Rust slice; the separate Rust structural validator still
does not replace full document preparation in existing clients.
