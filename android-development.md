# Android development

## Apple Silicon macOS setup

Run `scripts/setup-android-macos` on an Apple Silicon Mac. It installs Homebrew
OpenJDK 17, Python 3.12 for the shared example backend, and Android command-line
tools. The project-local SDK then gets platform tools, API 36/build tools 35,
the emulator, and ARM64 system images for API 24 and API 36. Gradle is downloaded
by the checked wrapper. The script creates `relo-api24` and `relo-api36`, then
builds and runs unit tests. `scripts/android` uses launchd for the emulator and
the existing shared backend launch agent on macOS.

```bash
scripts/android doctor
scripts/android start relo-api36 --window
scripts/android launch
scripts/android instrumented
scripts/android examples
scripts/android examples-test
scripts/android stop
```

Android Studio is optional for editing; the command-line workflow contains all
tools needed to build, test, and run the apps. The Linux installation history
below applies to the original x86_64 machine.

Android is the first implementation platform. The shared document format and
behavior contracts remain in [the technical design](native-ui-technical-design.md).
Setup date: 13 September 2026, Linux x86_64 (CachyOS), Ryzen 7 5800X, 32 GiB RAM.

## Current example implementation

The View renderer and examples app are now implemented locally. The examples use
one Activity, a gallery Fragment, eight feature Fragments with their own
ViewModels and session lifetimes, and native DialogFragments for host dialogs.
See [the app guide](android/examples-app/README.md) for per-screen binding patterns
and [the backend guide](backend/README.md) for app-owned XML, data and services.
The backend does not extract Markdown or import reference example code at runtime.

```bash
scripts/android examples
scripts/android examples-test
scripts/android examples-screenshots
python3 -m unittest discover -s backend
```

The renderer now includes a portable flex layout engine and a modern semantic theme.
See [the styling and layout guide](android/relo-views/README.md) for the supported
Tailwind-style subset, examples and deliberate browser differences.

The original toolchain verification history below predates this implementation;
it is not the current feature inventory. Compose hosting/custom composable work
and the complete compatibility matrix remain separate from this View examples app.

## Decisions

| Decision | Working baseline |
| --- | --- |
| Rendering | One native Android View renderer; Compose hosts it with AndroidView |
| Portable core | Kotlin/JVM, Android-free; share behavior fixtures with future Swift implementation |
| Initial component scope | View and Compose; Fragment-backed custom components deferred (confirmed by Scott) |
| Existing Fragment hosts | Included; distinct from a Fragment-backed custom component |
| Android floor | API 24 for View and Compose |
| Build baseline | AGP 8.11.1, Gradle 8.13, Kotlin/plugins 2.2.21, JDK 17, JVM target 11 |
| SDK | compileSdk 36; smoke app targetSdk 36; AGP-default Build Tools 35.0.0 |
| Coordinates | `com.relo_ui` / version `0.1.0-dev`; local development coordinates |
| Runtime dependencies | Section 20 versions captured in `android/gradle/libs.versions.toml` |
| Navigation, networking, images, DI | Host-owned integrations; Image has a dependency-free default loader, replaceable per attachment |
| Process death | Host reloads document; no automatic arbitrary draft persistence |

Public release timing is still open. Source maps and optional client-bundled
template registration remain separate design decisions in Section 21.

The [AGP compatibility table](https://developer.android.com/build/releases/agp-8-11-0-release-notes)
and [Kotlin compatibility table](https://kotlinlang.org/docs/gradle-configure-project.html)
support this build pairing. Successful scaffold builds verify dependency resolution,
not the future library's semantic or device compatibility.

## Installed tooling and layout

`scripts/android-env.sh` selects everything without changing the user's shell profile:

| Path | Purpose |
| --- | --- |
| `.android-dev/jdk` | Eclipse Temurin JDK 17.0.20.1+1 |
| `.android-dev/sdk` | Command-line tools 19.0, platform-tools, emulator, SDK platform/build tools and system images |
| `.android-dev/user/avd` | `relo-api24` (AOSP x86_64), `relo-api36` (Google APIs x86_64) |
| `.android-dev/gradle-cache` | Gradle wrapper distributions and Maven dependencies |
| `android/` | Gradle wrapper, module scaffold, smoke app and tests |
| `artifacts/android/` | Local logs, screenshots, UI hierarchy and installation inventory |

The Java, command-line tools and bootstrap Gradle downloads are checksum-verified;
URLs and hashes are in `scripts/android-downloads.json`. The Gradle wrapper also
checks its distribution SHA-256. SDK packages are installed by Google's sdkmanager;
their actual revisions are recorded in `artifacts/android/sdk-packages.txt`.
Rerunning setup can fetch newer SDK tool/image revisions; the Gradle catalog is pinned.

Run `scripts/setup-android` to reproduce installation on Linux x86_64. It requires
Python 3.12+, curl and network access and prompts for SDK licenses on a fresh machine.
The current machine's required licenses were accepted during the requested setup.
Use `source scripts/android-env.sh` before opening `android/` in an IDE if desired.
Android Studio, NDK, CMake, Node-based automation and an MCP server are not required
for this Kotlin/CLI workflow; Android Studio has not been installed.

## Host emulator prerequisite

The initial host check found installed KVM modules but no `/dev/kvm`. Follow-up
diagnosis after `modprobe kvm_amd` returned `Operation not supported` confirmed
`SVM disabled (by BIOS) in MSR_VM_CR` in the boot kernel log. The host is a Gigabyte
B550I AORUS PRO AX with a Ryzen 7 5800X. Scott enabled SVM in firmware and applied
the commands below; subsequent verification reports `KVM (version 12) is installed
and usable`. Both AVDs now boot with hardware acceleration. For future recovery,
enable SVM Mode in UEFI/BIOS, save and reboot, then run in the user's terminal:

```bash
sudo modprobe kvm_amd
sudo setfacl -m u:scott:rw /dev/kvm
```

This requires the user's local sudo authentication; do not enter passwords in chat.
The ACL is temporary and may need reapplying after reboot. For persistent access,
an administrator can configure KVM module loading and the distro's `kvm` group/udev
policy, then start a new login session. No system-wide permission changes were made
by the setup scripts. If module loading fails, inspect the error and firmware SVM
setting. See [Android emulator acceleration](https://developer.android.com/studio/run/emulator-acceleration).

## Chat-controlled workflow

Codex can run local development commands using its shell capabilities; see
[official Codex documentation](https://learn.chatgpt.com/docs/codex/cli).
Here, `scripts/android` exposes the Android workflow directly to this task.
Host execution may be needed for downloads, Gradle sockets, ADB and KVM. The current
workspace sandbox hides devices and restricts networking; it should remain enabled.
This setup applies to Codex on this machine, not an unconnected browser-only chat.

```bash
scripts/android doctor
scripts/android build
scripts/android test
scripts/android lint
scripts/android release
scripts/android start relo-api36
scripts/android launch
scripts/android instrumented
scripts/android screenshot
scripts/android hierarchy
scripts/android logs
scripts/android stop
```

`start` requires a running systemd user manager and starts a transient user service
named `relo-emulator-5554` (or the selected port). This keeps the emulator alive when
the chat shell cleans up its child processes; `nohup` alone did not do so in this
environment. The service is not enabled at login; run `start` again after reboot.
`stop` shuts down the emulator and the transient service is collected automatically.
Inspect service failures with `systemctl --user status relo-emulator-5554`.

`start` defaults to a headless emulator with software graphics and hardware CPU
acceleration. Add `--window` to show it on the desktop. Startup waits up to 240 seconds;
logs are in `artifacts/android/relo-api36.log`. Snapshots are disabled for predictable
cold boots; userdata is retained. Stop before switching AVDs on the same port.

To run the minimum API separately:

```bash
ANDROID_SERIAL=emulator-5556 scripts/android start relo-api24
ANDROID_SERIAL=emulator-5556 scripts/android launch
ANDROID_SERIAL=emulator-5556 scripts/android instrumented
ANDROID_SERIAL=emulator-5556 scripts/android stop
```

For a physical device, enable USB debugging, accept the device's authorization
prompt, check `scripts/android devices`, and set `ANDROID_SERIAL` to its serial.
USB permissions may require distro-specific udev setup; no physical device was
connected during initial setup. `adb reverse tcp:8080 tcp:8080` is available through
`scripts/android adb` when a future test server needs localhost forwarding.

Examples of task requests: “Build and run on API 36”, “Run device tests on API 24”,
“Tap Increment and show the screenshot”, or “Inspect the crash logs and fix the app.”
Use instrumentation for reliable semantic UI assertions, lifecycle and input tests.
Raw `tap`, `text`, `key`, screenshots and hierarchy dumps support interactive inspection.

## Initial toolchain verification history

Initial verification results:

- Debug libraries, smoke APK and instrumentation APK: built successfully.
- Plain-JVM Kotlin serialization/coroutine test: 1 passed.
- Existing Python shared-component bundler tests: 12 passed.
- Android lint: no errors. The smoke app has four warnings (backup rules, missing
  application icon and two native TextView localization warnings); library scaffolds
  have none.
- R8 release APK: built successfully, unsigned. R8 emits one warning from the
  kotlinx.serialization dependency's bundled keep rules.
- View-only dependency graph: no Compose dependency.
- KVM acceleration: verified after enabling firmware SVM.
- API 24 and API 36: booted, installed and launched the smoke app; the instrumented
  button-input and Activity-recreation test passed once on each API. API 24 reports
  that optional additional test output is unsupported; the test itself passes.
- Emulator persistence: verified across separate chat commands using systemd user
  services. The original background-shell launcher was replaced after it exited
  with its owning shell.
- Interactive inspection: captured both emulator screenshots, read the API 36 UI
  hierarchy and logcat, and sent a direct ADB tap. The resulting hierarchy and
  screenshot both show `Count: 1` and `Native View count: 1`.

Evidence: `artifacts/android/build.log`, `checks.log`, `view-dependencies.txt` and
`emulator-preflight.log`; Gradle test/lint reports are under each module's build directory.
The old preflight log records the resolved KVM blocker. Successful device runs are
in `instrumented-api24.log`, `instrumented-api36.log`, `test-report-api24/` and
`test-report-api36/` under `artifacts/android/`. Gradle's device-test cleanup removes
the test application; use `scripts/android launch` to reinstall it for inspection.

At the initial toolchain milestone, the module boundaries and dependencies were scaffolded. The smoke app compiles Compose,
embeds a native TextView through AndroidView, and offers an increment button. Its
instrumented test checks input and Activity recreation. The JVM smoke test checks
Kotlin serialization and coroutine execution without Android. These are toolchain
probes; they did not validate a Relo public API or renderer.

Original implementation roadmap (recorded before the current View implementation):

1. Turn shared document/language examples into portable acceptance fixtures; implement
   envelope decoding, XML validation, typed values and bounded expression execution.
2. Implement logical sessions and staged reconciliation; keep Context and Views in
   disposable attachments. Specify cancellation and late-result behavior in tests.
3. Implement enough View primitives to mount the settings example in a Fragment.
4. Verify retained state, rotation during actions, cleanup, back navigation and
   rejection of simultaneous attachments.
5. Add RemoteSurface and one custom composable, then list reuse, IME, autofill,
   accessibility, RTL/font/theme changes and failure coverage.

Before release, add the separate modern AGP 9/API 37 consumer job and the broader
API/device matrix in Section 20. API 37 tooling, additional intermediate images and
physical-device coverage are not part of this initial baseline installation.
