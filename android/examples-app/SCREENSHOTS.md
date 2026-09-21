# Example screenshot walkthrough

With the API 36 emulator running, run from the repository root:

```bash
scripts/android examples-screenshots
```

The command starts the local Python backend, forwards its port to the emulator,
runs `ScreenshotWalkthroughTest`, pulls the real emulator PNGs, and creates
`artifacts/android/screenshots-api36/index.html`. Open that file for a gallery;
click any image for full resolution. The screenshots and gallery are ignored
local artifacts. No external map or AI provider is used.

The walkthrough covers all eight examples, gallery scrolling, settings editing,
Activity recreation and save, server validation failure, the privacy dialog,
map dragging and recentering, post expansion and likes, product selection and
cart confirmation, hotel search results and an empty result, shared favorites
and navigation, structured chat cards, a draft, partial streaming and completion.
It asserts the relevant UI or session state before capturing each transition.

These frames demonstrate the exercised states on API 36; they do not establish
full device compatibility or replace semantic and lifecycle tests. The capture
uses a fresh in-memory demo session each run. Gradle removes the app after device
tests; run `scripts/android examples` to reinstall and explore it manually.
