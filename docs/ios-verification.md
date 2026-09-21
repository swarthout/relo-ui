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
scripts/ios examples
scripts/ios screenshot artifacts/ios/gallery.png
```

The gallery must contain eight rows from `GET /examples`, and every feature must mount its unmodified `/ui/<screen>` envelope. Test actions use a known `X-Demo-Session` and verify effects over HTTP with that identifier. Local cleartext permission exists only in the demo target.

Generated DerivedData, backend logs, xcresult bundles, screenshots, and galleries remain under ignored `artifacts/ios/`.

## Manual review

- Check all eight roots plus saved/error/busy, expanded-list, empty, chat-card, and route states.
- Verify actual backend PNGs, stable image geometry, map pan/recenter, and shared favorites.
- Check light/dark, larger text, RTL/reverse, focus/composition, keyboard obstruction, and SwiftUI content sizing.
- Confirm canceled back gestures retain the screen while confirmed removal closes it.

Do not describe this as verified iOS 16 runtime compatibility until that runtime or a corresponding device has been exercised.
