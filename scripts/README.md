# Development commands

Run these helpers from any working directory. Arguments and output paths are
explained by each helper's `help` command or the linked guide.

| Entry point | Purpose |
| --- | --- |
| `scripts/android` | Android builds, tests, emulators and examples; [setup](../docs/development/android.md) |
| `scripts/ios` | Apple builds, tests, simulators and examples; [setup](../ios/README.md) |
| `scripts/backend` | Shared Python server lifecycle, tests, optional AI setup and evaluation |
| `scripts/rust` | Shared engine build, tests, bindings and solver benchmark |
| `scripts/components` | Component copy/build/prune CLI |
| `scripts/clean` | Preview or remove disposable local artifacts |

`setup-android`, `setup-android-macos`, and `setup-rust` install maintainer tools.
`motion`, `package-rust-*`, `check-rust-android`, `rust-license-inventory`, and
`test-uniffi-mismatch` support native builds and distribution; see
[the Rust guide](../rust/README.md).

`sync-reference-components.py` updates backend catalog dependencies and
`prune-reference-components.py` traces all relevant entries before pruning
application-owned copied definitions. See [reference applications](../docs/examples/components-reference-apps.md).
`screenshot-gallery.py` formats generated screenshot output.

Generated binaries, bindings, SDK archives and logs stay in ignored paths. See
[artifact ownership](../docs/development/artifacts.md) for cleanup exclusions.
