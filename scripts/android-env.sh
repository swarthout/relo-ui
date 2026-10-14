#!/usr/bin/env bash
# Source from any working directory. Tooling and caches stay in the workspace.
RELO_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
export RELO_ROOT
if [[ "$(uname -s)" == Darwin ]]; then
  export JAVA_HOME="$(brew --prefix openjdk@17)/libexec/openjdk.jdk/Contents/Home"
else
  export JAVA_HOME="$RELO_ROOT/.android-dev/jdk"
fi
export ANDROID_HOME="$RELO_ROOT/.android-dev/sdk"
# AGP rejects distinct strings even when both paths resolve to the same SDK.
# ANDROID_HOME is authoritative; remove the deprecated runner-provided alias.
unset ANDROID_SDK_ROOT
export ANDROID_USER_HOME="$RELO_ROOT/.android-dev/user"
export ANDROID_AVD_HOME="$ANDROID_USER_HOME/avd"
export GRADLE_USER_HOME="$RELO_ROOT/.android-dev/gradle-cache"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/19.0/bin:$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p "$ANDROID_USER_HOME" "$ANDROID_AVD_HOME" "$GRADLE_USER_HOME" "$RELO_ROOT/artifacts/android"
