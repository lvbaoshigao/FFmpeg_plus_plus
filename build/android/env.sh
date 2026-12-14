#!/usr/bin/env bash
# Source in the Android build scripts. All generated files stay outside the NDK.
FFMPEGPP_ROOT="${FFMPEGPP_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)}"
FFMPEGPP_CACHE="${FFMPEGPP_CACHE:-$FFMPEGPP_ROOT/android/build/codec}"
mkdir -p "$FFMPEGPP_CACHE"
export ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Android/Sdk}}"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export NDK_HOME="${NDK_HOME:-$ANDROID_HOME/ndk/28.2.13676358}"
export GRADLE_USER_HOME="${GRADLE_USER_HOME:-$HOME/.gradle}"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"
export FFMPEGPP_ROOT FFMPEGPP_CACHE
