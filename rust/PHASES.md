# Rust migration PR stack

| Phase | Review | Implementation and checks |
| --- | --- | --- |
| 0 | [#6](https://github.com/swarthout/relo-ui/pull/6) | Toolchain, workspace, structural validator, CLI, all three bindings and mobile cross-builds |
| 1 | [#7](https://github.com/swarthout/relo-ui/pull/7) | Shared native corpus, Android contract snapshot, explicit Swift discrepancies; native and Rust tests pass |
| 2 | [#8](https://github.com/swarthout/relo-ui/pull/8) | Portable language/document parsing and preflight; Rust and all bindings pass |
| 3 | [#9](https://github.com/swarthout/relo-ui/pull/9) | Evaluated built-ins, keyed graph/state preparation, client decode requests and transactional commit; Rust and all bindings pass |
| 4 | [#10](https://github.com/swarthout/relo-ui/pull/10) | Resumable scripts, effect checkpoints/cancellation, Unix CLI/NDJSON, portable mocked verifier; Rust, native corpora, bindings and Swift trace comparison pass |
| 5 | Current PR | Rust-backed facades, prebuilt native/Python packages, backend adoption; native integration and Linux baseline tests pass |
| 6 | Pending | Shared layout and primitive policy |

Each PR targets the preceding phase branch. Review and merge in this order;
retarget the next PR when its predecessor merges. Build outputs/logs stay under
ignored directories. Native renderer ownership and platform/version baselines are
preserved throughout the migration.
