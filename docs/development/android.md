# Android development

To use the SDK in an existing app, see [installation from Maven Central](../../website/docs/integration/android.mdx#install).

Use `scripts/android` for Android builds, tests and emulator control. Android has
one View renderer; Compose hosts it through AndroidView. Kotlin facades delegate
portable semantics to the shared Rust engine.

| Module | Responsibility |
| --- | --- |
| `relo-core` | Android-free public core facade |
| `relo-views` | Native View renderer |
| `relo-compose` | Compose hosting |
| `relo-ui` | Convenience entry point |
| `examples-app`, `smoke-app` | Runnable demos and toolchain/release checks |

Keep minSdk 24, compileSdk 36, JDK 17 and JVM target 11. Versions are pinned in
[the Gradle catalog](../../android/gradle/libs.versions.toml) and wrapper.
See the [document reference](../../website/docs/reference/document.mdx) for the
shared contract. Implemented Android behavior and tests are UIKit's parity baseline.

## Setup

On Apple Silicon macOS, run `scripts/setup-android-macos`. On Linux x86_64, run
`scripts/setup-android`. The setup helpers install workspace-local SDK tools and
create API 24 and API 36 AVDs; the Mac helper uses Homebrew OpenJDK 17 and Python
3.12. Android Studio is optional. Fresh installs require network access and SDK
license acceptance. Download checksums are in `scripts/android-downloads.json`.

Native source builds also need the pinned Rust toolchain and Android NDK described
in [Rust setup](../../rust/README.md). The setup helpers and build scripts are the
source of truth for installed package versions.

`scripts/android-env.sh` selects the tools without changing shell profiles:

| Path | Purpose |
| --- | --- |
| `.android-dev/sdk` | SDK, emulator, NDK and system images |
| `.android-dev/jdk` | Linux JDK; macOS uses Homebrew OpenJDK 17 |
| `.android-dev/user/avd` | Emulator definitions and retained userdata |
| `.android-dev/gradle-cache` | Wrapper distributions and dependencies |
| `artifacts/android/` | Disposable logs, screenshots and hierarchy output |

Linux emulators need working `/dev/kvm` access and a systemd user manager. If
`emulator -accel-check` fails, check firmware virtualization and your distribution's
KVM group/udev configuration. The Mac helper uses launchd and ARM64 emulator images.

## Build, test and run

On a fresh checkout, run `scripts/android package` once. It stages generated
bindings and host/device Rust libraries in ignored directories. Re-run it when
the shared engine or a binding version changes. See the
[SDK packaging guide](../../rust/DISTRIBUTION.md).

```sh
scripts/android doctor
scripts/android build
scripts/android test
scripts/android lint
scripts/android release
scripts/android start relo-api36 --window
scripts/android examples
scripts/android examples-test
scripts/android examples-screenshots
scripts/android stop
```

`start` defaults to a headless emulator with software graphics and hardware CPU
acceleration. It waits up to 240 seconds and uses a named user service to keep the
emulator alive across shell commands. Snapshots are disabled; userdata is retained.
Stop an emulator before switching AVDs on the same port.

To use the minimum API on a second emulator:

```sh
ANDROID_SERIAL=emulator-5556 scripts/android start relo-api24
ANDROID_SERIAL=emulator-5556 scripts/android launch
ANDROID_SERIAL=emulator-5556 scripts/android instrumented
ANDROID_SERIAL=emulator-5556 scripts/android stop
```

For physical devices, enable USB debugging, authorize the host, run
`scripts/android devices`, and set `ANDROID_SERIAL`. The examples helper forwards
backend port 8080 with `adb reverse`. `launch` and `instrumented` target the smoke
app; `examples` and `examples-test` target the runnable gallery.

`scripts/android screenshot`, `hierarchy`, `logs`, `tap`, `text`, `key` and `adb`
support interactive inspection. Prefer instrumentation for reliable semantic,
lifecycle and input assertions.

See [the examples host guide](../../android/examples-app/README.md),
[styling and layout](../../android/relo-views/README.md),
[image loading](../../android/relo-views/IMAGES.md), and
[shared backend](../../backend/README.md) for implementation details.
[Testing and coverage limits](../testing/README.md) distinguish build targets
from runtime/device certification. [Artifact cleanup](artifacts.md) retains SDKs,
AVDs and caches.
