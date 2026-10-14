# ReloUI

ReloUI is an experimental server-driven native UI runtime with native Android
View and iOS UIKit renderers. Both clients consume the same versioned document
format and the same Python example backend.

- `android/` contains the Kotlin core facade, View renderer, Compose host, and examples.
- `ios/` contains the Swift core facade, UIKit renderer, SwiftUI host, and examples.
- `backend/` owns shared example documents, data, images, and services.
- `native-ui-technical-design.md` defines the cross-platform contracts.

See `android-development.md` and `ios/README.md` for platform setup and commands.

The shared Rust engine owns parsing, validation, expressions, logical sessions,
layout and primitive policy. Native facades retain rendering, custom decoding, and
host scheduling. See [the migration decisions](rust-sharing-plan.md) and
[Rust setup, tests and packaging](rust/README.md).

[Relo UI Components](components/README.md) provides a copy CLI, editable XML
components, a neutral theme, and secure Lucide geometry. Its approved
[design](relo-ui-components-design.md) and [coverage ledger](components/COVERAGE.md)
track the iOS-first implementation and Android parity work.

The [animation and transition API](relo-ui-motion-design.md) covers
shared motion utilities, Wave-inspired critically damped springs, presence,
layout, and component defaults. Its canonical Rust implementation is integrated with both native renderers.

Motion compilation and sampling use shared Rust through C/JNI, with one native frame clock per attachment. Source builds require the pinned Rust toolchain; use `scripts/ios` and `scripts/android` to generate and link the native libraries. See [Rust setup and motion packaging](rust/README.md#motion-integration).
