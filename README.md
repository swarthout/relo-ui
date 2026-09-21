# ReloUI

ReloUI is an experimental server-driven native UI runtime with native Android
View and iOS UIKit renderers. Both clients consume the same versioned document
format and the same Python example backend.

- `android/` contains the Kotlin core, View renderer, Compose host, and examples.
- `ios/` contains the Swift core, UIKit renderer, SwiftUI host, and examples.
- `backend/` owns the eight shared example documents, data, images, and services.
- `native-ui-technical-design.md` defines the cross-platform contracts.

See `android-development.md` and `ios/README.md` for platform setup and commands.

