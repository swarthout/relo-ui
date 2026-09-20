# ReloUI Apple-platform development

This repository is preparing an iOS implementation of the ReloUI contracts.
The current app is a toolchain smoke test, not a Relo renderer.

Use `scripts/ios` from the repository root. It selects the full Xcode install
without relying on the machine-wide `xcode-select` setting.

- Inspect tooling: `scripts/ios doctor`
- Generate the Xcode project: `scripts/ios generate`
- Build the smoke app: `scripts/ios build`
- Run tests: `scripts/ios test`
- Start the simulator: `scripts/ios start`
- Install and launch: `scripts/ios launch`
- Capture a screenshot: `scripts/ios screenshot`
- Shut down the simulator: `scripts/ios stop`

Keep deployment target iOS 16 unless the technical design changes. Do not treat
the smoke app as validation of the future parser, renderer, lifecycle,
accessibility, input, or compatibility matrix.

