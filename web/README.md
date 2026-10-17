# ReloUI web

Browser support uses the same Rust engine as Android/iOS. The implementation is
being delivered in the phases in [the plan](../docs/design/web-platform-plan.md).

Maintainers need Node 24.10.0/npm 11.6.1, the pinned Rust toolchain,
`wasm32-unknown-unknown`, and wasm-bindgen-cli 0.2.129. Local downloaded tools may
live under ignored `artifacts/web/toolchain`; `scripts/web` also finds installed
tools on PATH. SDK consumers do not need Rust or wasm-bindgen.

```sh
scripts/web doctor
scripts/web install
scripts/web wasm
scripts/web browsers
scripts/web typecheck
scripts/web test
scripts/web dev
```

The phase-0 `/spike/` page exercises actual Wasm sessions, a registered React
control, browser text measurement and canonical Rust flex placement. It is an
internal portability harness, not an application API example. Browser engines,
dependencies, generated Wasm, screenshots and reports are ignored build output.
