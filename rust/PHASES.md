# Rust migration PR stack

| Phase | Review | Implementation and checks |
| --- | --- | --- |
| 0 | [#6](https://github.com/swarthout/relo-ui/pull/6) | Toolchain, workspace, structural validator, CLI, all three bindings and mobile cross-builds |
| 1 | [#7](https://github.com/swarthout/relo-ui/pull/7) | Shared native corpus, Android contract snapshot, explicit Swift discrepancies; native and Rust tests pass |
| 2 | In progress | Portable language/document parsing and preflight |
| 3 | Pending | Evaluated inputs and staged graph preparation |
| 4 | Pending | Logical runtime and headless verifier |
| 5 | Pending | Native facade/package/server adoption |
| 6 | Pending | Shared layout and primitive policy |

Each PR targets the preceding phase branch. Review and merge in this order;
retarget the next PR when its predecessor merges. Build outputs/logs stay under
ignored directories. Native renderer ownership and platform/version baselines are
preserved throughout the migration.
