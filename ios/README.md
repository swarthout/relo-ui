# ReloUI for iOS

## Install

Add the [published Swift package](https://github.com/swarthout/relo-ui/releases/tag/0.1.0-rc.1)
in Xcode 16 or later under **File → Add Package Dependencies** using the package URL
`https://github.com/swarthout/relo-ui.git`.
Select the **Exact Version** requirement and enter `0.1.0-rc.1`. Link the products
your app uses. SwiftPM downloads the matching native libraries, so SDK consumers
can build without installing Rust.

The package provides these library products:

- `ReloCore`: Swift core facade over shared Rust parsing, language, sessions and layout. It has no UIKit or SwiftUI dependency.
- `ReloUIKit`: the single native renderer, controls, themes, images, custom `UIView` adapters, and `RemoteViewController`.
- `ReloUI`: the UIKit-facing convenience runtime.
- `ReloSwiftUI`: `RemoteView`, a thin `UIViewControllerRepresentable` host. It is not a second renderer.

- `ReloUIComponents` provides the native adapters for the shared XML component library.

The minimum iOS deployment target is 16. On macOS 13 or later the package supports
the Core APIs and validator. The native renderer and SwiftUI host use UIKit.

## Develop from a checkout

The XcodeGen example projects use the local maintainer manifest at
`ios/Package.swift` to test source and Rust changes together.

### Setup and commands

The helper selects full Xcode. It builds and stages shared Rust bindings for
native commands. Install the [pinned Rust toolchain](../rust/README.md) before
running a source checkout. Generated projects, DerivedData, results, logs, and screenshots stay under ignored paths.

```bash
scripts/ios doctor
scripts/ios generate
scripts/ios build
scripts/ios test
scripts/ios start
scripts/ios launch
scripts/ios screenshot
scripts/ios stop
```

Set `IOS_SIMULATOR_NAME` or `IOS_SIMULATOR_UDID` to override the iPhone 18 Pro. The gallery screenshot helper uses `python3.12` from `PATH`. Set `RELO_PYTHON` to select a different executable. The shared `scripts/backend` helper owns a user LaunchAgent named `com.reloui.demo-backend`; `backend-stop` never searches for or kills unrelated Python processes. Port 8080 must be free or already serving the Relo health endpoint.

Smoke compatibility commands are `smoke-build`, `smoke-test`, and `smoke-launch`. Canonical demo commands are `examples`, `examples-test`, and `examples-screenshots`.
The gallery includes **SwiftUI hosting** as a list entry alongside the other demos.

Run `scripts/ios performance-test` for opt-in optimized 60 Hz scroll workloads on
the components, Airbnb and Steam examples. Export JSON attachments with
`scripts/ios test-attachments RESULT.xcresult OUTPUT_DIRECTORY`. See
[performance results and methodology](../docs/testing/performance.md) for loading/focus
benchmarks, regression checks and the limits of simulator frame measurements.

The gallery's **AI chat · interactive responses** uses a general-purpose assistant
with persistent local history, AI-authored component layouts, todo/shopping-list
mini apps, curated shopping and native MapKit cards. Run `scripts/ios chat-setup`
before starting the backend. See [AI chat](../docs/examples/ai-chat.md) for setup, action
contracts and the `chat-test`, `chat-eval` and `chat-live-test` workflows.

The Airbnb-style stress example is available in the ExamplesApp gallery as
**Airbnb-style Explore**. For a direct simulator launch, run the example backend
and launch `com.reloui.examples --screen airbnb-explore`. The related screens
(`airbnb-stay`, `airbnb-activity`, and `airbnb-saved`) are also gallery entries.

The Steam-style dark storefront is available as `--screen steam-home`; select a
featured game to open `steam-game`. The game page supports swipeable media,
wishlist state through the demo backend, and a sample purchase action.
Every demo has an **Examples** button in the host navigation bar to return directly
to the gallery, including direct launches, nested detail screens, chat history
and SwiftUI hosting. The native back button remains available for individual steps.
Both experiences use server-defined cards, media, icon actions, and purchase or
booking panels built from shared primitives. Steam's application chrome is composed from shared XML; the native host owns routing. Wishlists use the example backend's session-scoped favorites service.

## Host API sketch

```swift
let runtime = ReloUI()
runtime.action("account.save") { (draft: Draft) async throws -> Saved in /* host work */ }
let document = try RemoteDocument.decode(envelopeData)
let session = try runtime.session(document: document)
let controller = RemoteViewController(session: session, sizing: .viewport)
```

Register native views with `viewComponent`. Props are inferred from the adapter's `Decodable` associated type; XML primitive literals retain their origin and bound strings are not coerced into numbers. Sessions snapshot registrations. A session has one active native attachment and must be explicitly closed when its logical owner is permanently discarded.

See [the parity matrix](../docs/testing/ios-parity-matrix.md) and
[testing and verification](../docs/testing/README.md).
