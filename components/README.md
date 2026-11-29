# Relo UI Components

Editable server XML components over Relo UI. The registry targets the pinned
shadcn/ui `base-nova` preset with neutral light/dark colors. The [coverage ledger](COVERAGE.md) records implementation and verification.
The shared XML runs on iOS 16 with UIKit and Android API 24+. These packages are
installed from this checkout; this change does not publish a public release.

Install the copy CLI from this repository:

```sh
python3 -m pip install ./components
# Run inside your backend application directory:
relo-components init --path server/ui
relo-components add button card input field dialog checkbox
relo-components icon add heart arrow-right
```

For repository development, use `scripts/components` instead of the installed
`relo-components` command. `list` lists registry items; `icon list` lists the
1,870 pinned Lucide icons. Only requested icons and component dependencies are
copied. The runtime contains a bounded vector renderer, not an icon bundle.

Remove unused definitions after composing your application's screens:

```sh
relo-components prune --entry screens/home.xml --entry screens/details.xml --dry-run
relo-components prune --entry screens/home.xml --entry screens/details.xml
```

Include every application entry point. Prune follows XML references transitively,
including slot contents and conditional branches, using the same dependency walk
as `build`. `--keep ComponentName` retains a component and its dependencies for
native or other usages that are not expressed in the entry XML. Repeat `--keep`
as needed. If application recipes live outside the configured component directory,
pass their directories with repeated `--include`; those definitions participate in
dependency tracing but are never deletion candidates.

The command lists each unused definition, flags edited/untracked files, and lists
any cached bases to remove. Deletion requires typing `yes`; cancellation or EOF
leaves files untouched. `--dry-run` only lists the plan. Themes, assets, licenses,
and the installed native package are retained. Imported lock-file entries and
fully removed family records are cleaned up; partially used families remain
tracked. Source changes during confirmation abort the operation for a new review.

For existing application-owned copies without CLI configuration, use
`prune --path path/to/components --entry screens/home.xml`. This mode leaves CLI
tracking metadata unchanged. Its deletion scope is still only the supplied
component directory; `--include` and `--keep` work in this mode too.

Add the `ReloUIComponents` product from the [Relo UI Swift package](../ios/README.md).
Register its functionality before creating any sessions.

```swift
import ReloUI
import ReloUIComponents

let runtime = ReloUI()
ReloUIComponents.install(into: runtime)
```

For Android, include the module from this checkout (as the example app does),
or build its local Maven artifact:

```sh
scripts/android gradle :relo-ui-components:publishAllPublicationsToLocalRepository
```

The artifact is `com.relo_ui:relo-ui-components:0.1.0-dev`; its POM imports the
Relo UI modules. Install those artifacts in the same repository with
`scripts/android package`. Register the package before creating sessions:

```kotlin
import com.relo_ui.components.ReloUIComponents

val runtime = com.relo_ui.views.ViewRuntime()
ReloUIComponents.install(runtime)
```

The Swift package uses a local dependency on `../ios`, so retain the checkout's
layout when adding it in Xcode. ReloCore stays UIKit-free; SwiftUI and Compose
remain hosts for their respective native renderers.

Copied XML can call calendar projection, selection and query services. The native
support package also registers one-buffer OTP editing and notification timing.
Generic layout, geometry, controls, motion and presentation belong to Relo UI.
Applications do not register individual components or icons in native code.

Author a screen using the pinned catalog, or bind the same prefix to
`urn:relo:local:server/ui` to use the copies installed by `add`:

```xml
<ui:Theme xmlns:ui="urn:relo:registry:relo" class="fill">
  <Column state="{name:'', agreed:false, open:false}" class="p-4 gap-4">
    <ui:Card>
      <ui:CardTitle text="Create account" />
      <ui:Input label="Name" placeholder="Your name" model="name" />
      <ui:Checkbox label="Accept terms" model="agreed" />
      <ui:Button label="Continue" on-press="set open to true" />
    </ui:Card>
    <ui:Dialog model="open" title="Welcome">
      <Text bind-text="name" />
      <Fill slot="footer">
        <ui:Button label="Done" on-press="set open to false" />
      </Fill>
    </ui:Dialog>
  </Column>
</ui:Theme>
```

Template literal props are strings. Pass booleans/numbers/records with `bind-*`:
`bind-enabled="false"`, `bind-value="42"`. `model` is a controlled value with
change forwarding; application state remains the owner. Slot contents retain
caller data/state. Classes override the root; anatomy parts can be edited directly.
Button variants: default, outline, secondary, ghost, destructive, link. Sizes:
default, xs, sm, lg, icon, iconXs, iconSm, iconLg.

Controlled composition uses explicit props rather than React context:

- `ui:TabsContent active`, accordion item `expanded`, and submenu `anchor`/`value`
  are explicit when composing parts yourself. Root accordion recipes can render
  controlled `items` directly. Triggers emit intent; application state handles
  navigation and custom composition.
- Select/Combobox take `items=[{id,label,enabled?}]`. `valueLabel` can label an
  externally selected value absent from the item list. Command uses bounded local
  search. When replacing a searched item source, change the invocation `key` to
  reset its local query state; remote search remains a host service.
- Calendar and DatePicker require an initial `page` projection in backend data.
  `uiCalendar.page` produces the same projection for subsequent months. Dates are
  ISO `YYYY-MM-DD`; range values are `{start,end}` with a nullable end. DatePicker
  stays open until a range has both endpoints. Supply `today`, locale, week start,
  min/max explicitly; the component has no hidden fixed date or system timezone.
- `ui:Table columns` sets shared tracks for every row. Basic Table supports equal
  tracks and native header/cell relationships; arbitrary content can be composed
  directly with Grid and semantic cell containers.
- `ui:ResizablePanelGroup model` uses `first`, `handle`, and `second` slots. The
  application owns the percentage and its persistence.
- `ui:Sidebar value` is `expanded`, `icon`, or `hidden`. The trigger's press event
  changes application state. Use `show` inside custom slot contents to adapt
  labels to the same state.

A notification queue uses caller-owned IDs and the shared reducer:

```xml
<Column xmlns:ui="urn:relo:registry:relo" state="{notifications:[]}">
  <ui:Button label="Save"
    on-press="call uiToast.push with {value:notifications,item:{id:'saved',title:'Saved',description:'Your changes were saved.',duration:5000}} into next; set notifications to next" />
  <ui:Toaster model="notifications" />
</Column>
```

Import `toast` (or `sonner`, which depends on it) for `ui:Toaster`. Queue projection
shows three active notifications and pauses waiting timers. Concurrent removals
are coalesced in XML; stale reducer results are discarded. Set `paused` while
interacting with notification content. Native timers also pause when hidden or
when their attachment enters the background. Replacing an ID updates its row;
a duration change resets its timer.

OTP slot chrome is XML, including custom groups:

```xml
<ui:InputOTP xmlns:ui="urn:relo:registry:relo" model="code" label="Verification code" bind-length="4">
  <ui:InputOTPGroup><ui:InputOTPSlot/><ui:InputOTPSlot/></ui:InputOTPGroup>
  <ui:InputOTPSeparator/>
  <ui:InputOTPGroup><ui:InputOTPSlot/><ui:InputOTPSlot/></ui:InputOTPGroup>
</ui:InputOTP>
```

The slot parts carry a bounded, inert `part="otp-slot"` geometry marker. Native
OTP draws each glyph/caret over its measured slot and retains one input buffer;
changing slot borders, sizes and grouping does not add native registrations.

Assemble one self-contained document for the existing Relo transport:

```sh
relo-components check --entry screens/account.xml
relo-components build --entry screens/account.xml --out build/account.xml
```

`build` includes transitive definitions and a diagnostic `.origins.json` map.
The SDK still preflights expressions, actions, native registrations and dynamic
values. The CLI does not execute scripts or load runtime imports. Editing
`themes/neutral.json` changes the theme embedded during `build`. All component
files and theme files are application-owned after copying.

```sh
relo-components diff button
relo-components update button --dry-run
relo-components update button
relo-components icon diff heart
relo-components icon update heart --dry-run
```

Updates preserve locally edited and unmanaged files. Review the diff and merge
edits yourself, or use explicit `--force` to replace them. `.relo-components/bases`
and `relo-components.lock.json` record copied originals. Definitions export a short name. The XML namespace selects the installed
catalog or the directory containing editable copies. Install the new catalog
and update the exact `registry` pin together when upgrading.
All configured paths remain inside the application directory. Registry files are
content hashed. No registry-provided installer, shell command or arbitrary URL runs.

Lucide is imported from a pinned source commit. The importer allows only simple
geometry and finite current-color paint. Native Icon parsing enforces byte,
segment, coordinate and normalized-size budgets before mounting. Each document
also limits aggregate geometry, counting repeated cached icons. SVG documents,
external resources, scripts, entities, active attributes, filters and transforms
are rejected. Multiple paint layers are composed from ordinary XML Icon nodes.
Upstream licenses are copied with the definitions/assets.

Scope excludes Chart, Data Table, Native Select, Menubar, Kbd, Hover Card,
Tooltip and blocks. Basic Table is included. React hooks and web portals are
replaced by explicit state, slots and attachment-owned native presentation.

Maintainer checks:

```sh
python3 components/tools/build_registry.py
python3 components/tools/audit_public_parts.py artifacts/shadcn-source.tar.gz
python3 components/tools/sync_examples.py
PYTHONPATH=components/cli python3 -m unittest discover -s components/cli/tests -v
scripts/ios core-test
scripts/ios components-test
scripts/ios examples-test
scripts/android gradle :relo-core:test :relo-ui-components:testDebugUnitTest
scripts/android examples-test
```

The shared backend's `components-controls` gallery uses copied XML and the same
native package setup as an application. No platform-specific backend fork exists.
