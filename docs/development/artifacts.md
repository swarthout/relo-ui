# Local artifacts and cleanup

Generated output belongs in ignored build directories or `artifacts/`. Run
`scripts/clean` from any working directory to preview its explicit disposable
paths. Use `scripts/clean --apply` to remove the listed paths when tests are idle.
Unknown paths are retained. The command refuses tracked files, symlinked paths,
and directories containing databases or virtual environments.

| Location | Ownership / retention |
| --- | --- |
| `artifacts/backend/` | Shared backend service log; retained while the service may be running |
| `artifacts/android/`, `artifacts/ios/` | Disposable walkthrough screenshots, logs, traces and result bundles |
| `artifacts/chat/conversations.sqlite3` and SQLite sidecars | Persistent user conversation/card/list/cart state; always retained |
| `artifacts/chat/evaluation.json`, `evaluation.sqlite3` | Latest live evaluation and input to `chat-live-test`; retained |
| Other unknown chat databases | Retained for individual review |
| `artifacts/chat/native-tests.sqlite3`, `native-live.sqlite3` and sidecars | Disposable isolated native test stores |
| `artifacts/chat/relo-chat-validate`, `artifacts/rust/`, `artifacts/motion/` | Validators, generated bindings, native libraries and packaging inputs; retained |
| Downloaded upstream archives and metadata | Component audit/import inputs; retained |
| `.android-dev/`, virtualenvs, build caches and DerivedData | Installed tooling and caches; outside routine cleanup |

Cleanup also removes obsolete one-off scripts and PR drafts from the artifact
root, Finder metadata at the repository root, and the superseded root/iOS
`ReloUISmoke.xcodeproj` scaffolds. The active `ios/ReloUIApple.xcodeproj` is retained. It does not remove credentials or change Git history. Keep maintained tools
under `scripts/` and test inputs under `fixtures/` or the relevant test resources.

Regenerate screenshots with the platform `examples-screenshots` helpers. Rebuild
motion bundles with `python3 examples/motion/bundle.py`. Recreate validators and
native libraries through [the Rust packaging guide](../../rust/DISTRIBUTION.md) or
`scripts/ios chat-validator` for the optional Swift verifier. These outputs are
retained by routine cleanup so existing source builds can continue offline.

New logs and test results accumulate after cleanup. Run the preview again when
needed; do not replace it with a recursive deletion of `artifacts/`.
