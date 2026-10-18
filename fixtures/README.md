# Cross-platform regression fixtures

These files are maintained test inputs, not generated reports or sample applications.
Keep them versioned with their consumers.

| Fixture | Purpose |
| --- | --- |
| `builtin-contracts.json` | Shared primitive contracts |
| `composed-media-controls.json`, `horizontal-paging.json` | Composed controls and paging behavior |
| `core-parity.json`, `runtime-traces.json` | Document, language and runtime parity |
| `layout-parity.json` | Portable layout policy |
| `layout-css.json` | Independently authored CSS geometry checked in Rust and real browsers |
| `motion/contract.json` | Shared animation contract |
| `rust-core/validation.json` | Portable Rust validation corpus |

Platform test resources hold additional focused inputs, including the original
eight Android document fixtures. Those remain useful even when an example's
live backend template evolves. See [testing](../docs/testing/README.md) and
[motion verification](../docs/testing/motion.md) for commands and coverage limits.
