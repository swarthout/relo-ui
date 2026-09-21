# iOS verification

## Baseline

- Private repository: `swarthout/relo-ui`.
- Imported source snapshot: `docs/imported-linux-source.sha256`.
- Xcode 27.0 (`27A266a`) and bundled Swift 6.4.
- XcodeGen 2.46.0.
- Homebrew Python 3.12 selected explicitly.
- iOS 27 runtime on an iPhone 18 Pro simulator.

## Reproduce

```bash
scripts/ios doctor
scripts/ios generate
scripts/ios backend-start
scripts/ios test
scripts/ios examples-screenshots
```

The gallery must contain eight rows from `GET /examples`, and every feature must mount its unmodified `/ui/<screen>` envelope. Test actions use a known `X-Demo-Session` and verify effects over HTTP with that identifier. Local cleartext permission exists only in the demo target.

Generated DerivedData, backend logs, xcresult bundles, screenshots, and galleries remain under ignored `artifacts/ios/`.

## Verified baseline (2026-09-20)

- `python3 -m unittest discover -s backend -v`: 17/17 backend tests passed on Linux and on the Mac.
- Shared component contract suite: 12/12 passed on Linux.
- `scripts/android test`: Gradle build succeeded on Linux (89 tasks); existing Android paths remained intact after consolidation.
- `swift test --package-path ios`: 14 `ReloCore` tests and one package-level `ReloUIKit` test passed on the Mac. This includes scalar-distinct Unicode record-key decoding, lookup, equality, and encoding.
- `scripts/ios test`: four real-server app tests, three simulator UI tests, and three UIKit integration tests passed, in addition to the package tests. The final app-suite rerun after the scalar-exact encoder change is `artifacts/ios/DerivedData/Logs/Test/Test-ExamplesApp-2026.09.20_21-16-04--0700.xcresult`.
- `scripts/ios examples-screenshots`: generated and manually reviewed 11 asserted states: all eight server screens, dark settings, larger-text settings, and UIKit embedded between ordinary SwiftUI content. The local gallery is `artifacts/ios/screenshots/index.html`.

The verified toolchain is Xcode 27.0 (`27A266a`), Swift 6.4, XcodeGen 2.46.0, Python 3.12.14, iOS 27.0, and an iPhone 18 Pro simulator. The package and generated targets have an iOS 16 deployment target, but only the installed iOS 27 runtime was executed.

## Coverage limits

The automated suite establishes compilation, all-eight-template mounting, representative state/lifecycle/layout behavior, and real backend effects. It does not certify every combination of UIKit trait changes, every image race, accessibility auditing, memory pressure, physical devices, iPad, or an iOS 16 runtime. Those remain follow-up certification work rather than implemented Android feature gaps.

## Manual review

- Check all eight roots plus saved/error/busy, expanded-list, empty, chat-card, and route states.
- Verify actual backend PNGs, stable image geometry, map pan/recenter, and shared favorites.
- Check light/dark, larger text, RTL/reverse, focus/composition, keyboard obstruction, and SwiftUI content sizing.
- Confirm canceled back gestures retain the screen while confirmed removal closes it.

Do not describe this as verified iOS 16 runtime compatibility until that runtime or a corresponding device has been exercised.
