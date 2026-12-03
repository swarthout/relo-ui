<img src="website/static/img/relo.svg" width="80" height="80" alt="Relo UI logo" />

# ReloUI

ReloUI is an experimental server-driven native UI runtime. Android Views and iOS
UIKit render the same versioned documents, backed by a shared Rust engine and
one Python example backend. A browser SDK renders the shared contract in the DOM
with optional React hosting. The native examples demonstrate embedding a
Relo view in Compose and embedding UIKit in SwiftUI.

## Install ReloUI

The public release candidate is available for existing applications.

| Platform | Package | Setup |
| --- | --- | --- |
| Android | `com.relo-ui:relo-ui:0.1.0-rc.1` on Maven Central | [Gradle setup](website/docs/integration/android.mdx#install) |
| iOS | `ReloUI` from Swift Package Manager at `0.1.0-rc.1` | [Xcode setup](ios/README.md) |
| Web | `@relo-ui/web@0.1.0-rc.1` on npm | [Web and React setup](web/README.md#install) |
| Python | `relo-core==0.1.0rc1` and `relo-ui-components==0.3.0` on PyPI | [Core API](rust/DISTRIBUTION.md) · [Components CLI](components/README.md) |

## Repository development

| Directory | Purpose |
| --- | --- |
| [android/](android/) | Kotlin facade, View renderer, examples and Compose smoke host |
| [ios/](ios/) | Swift facade, UIKit renderer, SwiftUI host, examples and smoke app |
| [rust/](rust/README.md) | Shared parsing, validation, expressions, sessions, layout and motion |
| [components/](components/README.md) | Editable XML library, copy CLI, native support and pinned icon geometry |
| [web/](web/README.md) | Wasm-backed DOM SDK, React integration and playground |
| [website/](website/README.md) | Documentation site, generated API reference and editable demos |
| [backend/](backend/README.md) | Shared demo templates, data, services and optional AI assistant |
| [examples/](examples/README.md) | Runnable demo index and shared offline motion sources |
| [fixtures/](fixtures/README.md) | Cross-platform regression inputs |
| [docs/](docs/README.md) | API references, development guides and verification methodology |
| [scripts/](scripts/README.md) | Supported development commands |

Start with the [examples](examples/README.md), [Android development setup](docs/development/android.md),
or [iOS development setup](ios/README.md#develop-from-a-checkout). The [document reference](website/docs/reference/document.mdx)
describes the protocol. The [Rust README](rust/README.md) describes what the shared engine owns.

The [documentation website](website/README.md) uses Docusaurus with editable,
previewable examples. Run `scripts/docs build` and `scripts/docs preview` to view it.

Generated projects, binaries, screenshots and logs are ignored. See
[artifact ownership and cleanup](docs/development/artifacts.md) before removing local output.

## License

Relo UI's original code is licensed under [Apache License 2.0](LICENSE).
See [NOTICE](NOTICE) for copyright and [Third-party material](THIRD_PARTY_NOTICES.md)
for upstream terms and attributions.
