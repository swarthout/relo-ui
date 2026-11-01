# Runnable examples

The native galleries exercise the same [Python backend](../backend/README.md).
Templates and seed data live in [backend/app/ui](../backend/app/ui/); native
registration, transport and navigation live in the platform applications.
There are no separate documentation-only implementations to synchronize.

| Example | Android | iOS | Shared source / guide |
| --- | --- | --- | --- |
| Settings, map, social feed, ecommerce, hotel search | Yes | Yes | [Screen templates](../backend/app/ui/screens/) |
| Shared travel components and favorites | Yes | Yes | `shared-explore`, `shared-hotel-details`; [authoring guide](../docs/examples/authoring.md) |
| Chat with simulated streaming and fixed cards | Yes | Backend endpoints retained | `ai-chat` template and demo chat service |
| Interactive AI chat | — | Yes | [Setup, persistence and verification](../docs/examples/ai-chat.md) |
| Component controls | Yes | Yes | `components-controls`; [component library](../components/README.md) |
| Fieldtrip · original travel planner | Yes | Yes | `components-fieldtrip`; [website examples](../website/README.md) |
| Sidequest · original game store | Yes | Yes | `components-sidequest`; [website examples](../website/README.md) |
| Airbnb and Steam flows | — | Yes | [Reference application guide](../docs/examples/components-reference-apps.md) |
| Focused API lessons | Core facade checks | Core facade checks | [Shared small documents](docs/README.md); browser previews on the docs site |
| Animation studio | — | Yes, offline | [Shared motion XML and bundler](motion/README.md) |
| Compose / SwiftUI hosting | Compose smoke app | SwiftUI gallery entry and smoke app | Platform guides below |

From the repository root, after platform setup:

```sh
scripts/android examples
scripts/ios examples
scripts/ios examples --screen settings
scripts/ios examples --screen animations
```

The helpers start the shared backend. Its standard demo endpoints require only
Python 3.12+, while interactive AI chat requires the optional setup described in
its guide. Motion pages work offline once bundled into the iOS app.

See the [Android application guide](../android/examples-app/README.md),
[Android development guide](../docs/development/android.md), and
[iOS guide](../ios/README.md) for host bindings, simulator/device selection and tests.
[Cross-platform fixtures](../fixtures/README.md) and platform test resources are
regression inputs rather than additional applications.
