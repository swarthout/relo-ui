# Android View examples

This is a single-Activity app with a Fragment and ViewModel for each example.
The gallery and native host dialogs are also Fragments. Run it with:

```bash
scripts/android examples
```

## Where to look

| Pattern | Source |
| --- | --- |
| Typed action calling an app service | `screens/settings/SettingsViewModel.kt`, `SettingsService.kt` |
| Native component registration and commands | `screens/map/MapViewModel.kt`, `DemoComponents.kt` |
| List items and server mutations | `screens/feed/FeedViewModel.kt` |
| Selection, cart and destination arguments | `screens/shop/ShopViewModel.kt` |
| Search action returning a result set | `screens/hotels/HotelsViewModel.kt` |
| Host-owned streaming snapshots | `screens/chat/ChatViewModel.kt` |
| Host binding shared by independent sessions | `data/FavoritesRepository.kt`, `screens/explore/`, `screens/details/` |
| View attachment in a Fragment | `ui/ReloScreenFragment.kt` |
| Session ownership, loading and safe UI events | `ui/ScreenViewModel.kt` |
| Back stack, explicit routes and arguments | `navigation/ExampleNavigator.kt` |

Paths above are relative to `src/main/kotlin/com/relo_ui/examples/`.

`MainActivity` owns window insets, navigation chrome and the Fragment container.
`ExamplesModel` supplies only the app-wide HTTP repository and shared favorites.
There is no global renderer, runtime registration list, or map of screen sessions.

Each feature ViewModel creates its own Relo runtime, registers the capabilities
used by its document, loads the envelope and owns the resulting logical session.
Settings uses serializable Kotlin arguments/results to illustrate a typed app
service. Other screens demonstrate JSON action results, native adapters, shared
host state and streaming without hiding those bindings in a global dispatcher.

## Fragment and session lifetimes

The shared `ReloScreenFragment` handles only loading/error UI and attaching a
`RemoteView`. It uses `viewLifecycleOwner`, releases the native attachment in
`onDestroyView`, and collects UI events only while its view is resumed.

The ViewModel belongs to the Fragment. Its session survives configuration changes
and stays alive while that Fragment is on the back stack. Popping the screen
clears the ViewModel, cancels screen work, and closes the session. Returning to the
gallery pops the example stack. Reopening a popped screen creates a new session
from backend data; unsaved drafts are not retained after that screen is discarded.

`FragmentManager` restores destinations and their arguments. Product/hotel IDs
are passed in Fragment arguments and used to request the selected backend record.
Native host dialogs use `DialogFragment`, so they also survive recreation.
The chat model resumes polling if a newly loaded conversation is still responding.
It does not retain Activity, Fragment, View or Context references.

Relo's `RemoteView.attach(session, viewLifecycleOwner, sizing)` already supports
ordinary Fragment hosting. These examples exercise that API; Fragment-backed
custom component registration remains outside the current component scope.

## Checks

```bash
scripts/android examples-test
scripts/android gradle :examples-app:lintDebug :examples-app:assembleRelease
scripts/android examples-screenshots
```

`FragmentLifecycleTest` verifies returning to the same draft/session, closing a
popped session, Activity recreation, restored destination arguments and shared
favorites across independent screens. Existing interaction, native renderer and
screenshot tests exercise the complete examples against the Python backend.

The maps, chat generation, booking handoff and ancillary native dialogs are demo
implementations. Templates and seed data live under `backend/app/`; the backend
has no runtime dependency on `examples/` Markdown files.

## Visual system and layout

The gallery and all eight examples now use a consistent semantic theme. The server-owned
XML composes bordered cards, outlined controls, spacing and typography using the same
public primitives available to a host app. See [the renderer guide](../relo-views/README.md)
for the supported flex utilities, native theme overrides and sizing rules.

`examples-screenshots` runs both the interactive walkthrough and the native appearance
fixtures, capturing 30 frames including dark colors and 150% text. The appearance fixtures
are test documents, not additional backend screens.
