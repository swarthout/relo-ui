# ReloUI development

This is a monorepo for the shared ReloUI document contract, Android implementation,
iOS implementation, Python example backend, and cross-platform fixtures.

Read `website/docs/reference/document.mdx` and the relevant API reference before
changing protocol behavior. Android's implemented behavior and tests are the parity baseline for UIKit. The backend and
templates under `backend/` are shared; do not fork platform-specific copies.

Use `scripts/android` for Android work and `scripts/ios` for Apple-platform work.
Keep generated artifacts under ignored build directories or `artifacts/`. Never
commit SDKs, caches, signing material, credentials, DerivedData, or virtualenvs.

Android architecture remains `relo-core` (platform-free), `relo-views` (View
renderer), `relo-compose` (Compose hosting), `relo-ui` (View convenience), and the
examples/smoke apps. Keep minSdk 24, compileSdk 36, JDK 17, and JVM target 11.

iOS architecture is `ReloCore` (UIKit-free), `ReloUIKit` (the sole renderer),
`ReloUI` (UIKit convenience), `ReloSwiftUI` (hosting only), and the examples/smoke
apps. Keep the deployment target at iOS 16. Native SwiftUI rendering and custom
SwiftUI component registration are out of scope until explicitly requested.

