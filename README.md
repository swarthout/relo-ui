<img src="website/static/img/relo.svg" width="80" height="80" alt="Relo UI logo" />

# ReloUI

ReloUI is an experimental server-driven native UI runtime. Android Views and iOS
UIKit render the same versioned documents, backed by a shared Rust engine and
one Python example backend. A browser SDK renders the shared contract in the DOM
with optional React hosting. The native examples demonstrate embedding a
Relo view in Compose and embedding UIKit in SwiftUI.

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
| [docs/](docs/README.md) | Design contracts, development guides and verification methodology |
| [scripts/](scripts/README.md) | Supported development commands |

Start with the [examples](examples/README.md), [Android setup](docs/development/android.md),
or [iOS setup](ios/README.md). The [technical design](docs/design/native-ui-technical-design.md)
defines the document contract; the [Rust migration decisions](docs/design/rust-sharing-plan.md)
explain engine ownership. Native facades retain rendering, custom decoding and host scheduling.

The [documentation website](website/README.md) uses Docusaurus with editable,
previewable examples. Run `scripts/docs build` and `scripts/docs preview` to view it.

Generated projects, binaries, screenshots and logs are ignored. See
[artifact ownership and cleanup](docs/development/artifacts.md) before removing local output.

## License

Relo UI's original code is licensed under [Apache License 2.0](LICENSE).
See [NOTICE](NOTICE) for copyright and [Third-party material](THIRD_PARTY_NOTICES.md)
for upstream terms and attributions.
