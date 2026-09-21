# iOS development

Setup date: 20 September 2026. The development host is an Apple-silicon Mac mini
running macOS 27 with Xcode 27 and the iOS 27 Simulator runtime.

## Scope

The checked-in `SmokeApp` is deliberately separate from the future ReloUI
library. Its SwiftUI app root embeds a small UIKit view controller through
`UIViewControllerRepresentable`. The tests exercise both the UIKit counter and
the launched app. This verifies the local Apple toolchain only.

The future library baseline from the technical design is iOS 16, Swift Package
Manager, and modules/products named `ReloCore`, `ReloUIKit`, `ReloSwiftUI`, and
`ReloUI`. None of those modules is implemented here yet.

## Installed tooling

- Xcode 27 at `/Applications/Xcode.app`
- Swift 6.4 bundled with Xcode
- iOS 27 Simulator runtime
- XcodeGen 2.46.0 from Homebrew
- Codex CLI 0.155.1 in `~/.local/bin`
- GitHub CLI with SSH Git transport

The machine-wide developer directory still points to Command Line Tools because
changing it requires an administrator password. `scripts/ios` sets
`DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer` for every command, so
builds and Simulator control do not depend on that global setting.

## Commands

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

Generated projects, build products, logs, and screenshots stay under ignored
paths. `project.yml` is the source of truth for the smoke Xcode project.

To use Codex interactively:

```bash
cd ~/Projects/relu-ui
codex
```

The first Codex launch requires the account owner to sign in with ChatGPT (or
choose another offered authentication method).

