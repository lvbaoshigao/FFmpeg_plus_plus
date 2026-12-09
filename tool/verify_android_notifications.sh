#!/usr/bin/env bash
# Pinned, standalone JVM verification; writes only to the selected temporary cache.
# FFMPEGPP_KOTLIN_SOURCE_DIR may point at a saved baseline for before/after evidence.
# --compile-android needs an existing official platform android.jar; never installs an SDK.
# Set FFMPEGPP_FLUTTER_JAR and FFMPEGPP_ANDROIDX_CORE_JAR to also compile MainActivity.
# FFMPEGPP_ANDROID_EXTRA_CLASSPATH may supply transitive jars (for example lifecycle-common-jvm).
set -euo pipefail

VERIFY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VERIFY_CACHE="${FFMPEGPP_KOTLIN_VERIFY_CACHE:-/tmp/ffmpegpp-kotlin-verify}"
VERIFY_SOURCE_DIR="${FFMPEGPP_KOTLIN_SOURCE_DIR:-$VERIFY_ROOT/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui}"
VERIFY_TEST_DIR="${FFMPEGPP_KOTLIN_TEST_DIR:-$VERIFY_ROOT/ffmpegpp_gui/android/app/src/test/kotlin/com/ffmpegpp/ffmpegpp_gui}"
VERIFY_MODE="${1:---jvm}"
case "$VERIFY_MODE" in
  --prepare|--jvm|--compile-android) ;;
  *) printf "Usage: bash tool/verify_android_notifications.sh [--prepare|--jvm|--compile-android]\n" >&2; exit 2 ;;
esac
for VERIFY_TOOL in java jar curl; do
  command -v "$VERIFY_TOOL" >/dev/null || { printf "Missing tool: %s\n" "$VERIFY_TOOL" >&2; exit 2; }
done
mkdir -p "$VERIFY_CACHE/lib" "$VERIFY_CACHE/runs"
VERIFY_MAVEN=https://repo.maven.apache.org/maven2
verify_download() {
  local artifact="$1"
  local destination="$VERIFY_CACHE/lib/${artifact##*/}"
  if [[ ! -s "$destination" ]] || ! jar tf "$destination" >/dev/null 2>&1; then
    printf "Download %s\n" "${artifact##*/}"
    curl --fail --location --retry 2 --connect-timeout 15 --max-time 180 \
      --silent --show-error "$VERIFY_MAVEN/$artifact" --output "$destination"
    jar tf "$destination" >/dev/null
  fi
}
verify_download org/jetbrains/kotlin/kotlin-compiler-embeddable/2.2.0/kotlin-compiler-embeddable-2.2.0.jar
verify_download org/jetbrains/kotlin/kotlin-stdlib/2.2.0/kotlin-stdlib-2.2.0.jar
verify_download org/jetbrains/kotlin/kotlin-script-runtime/2.2.0/kotlin-script-runtime-2.2.0.jar
verify_download org/jetbrains/kotlin/kotlin-reflect/1.6.10/kotlin-reflect-1.6.10.jar
verify_download org/jetbrains/kotlin/kotlin-daemon-embeddable/2.2.0/kotlin-daemon-embeddable-2.2.0.jar
verify_download org/jetbrains/kotlinx/kotlinx-coroutines-core-jvm/1.8.0/kotlinx-coroutines-core-jvm-1.8.0.jar
verify_download org/jetbrains/annotations/23.0.0/annotations-23.0.0.jar
verify_download org/json/json/20240303/json-20240303.jar
verify_download junit/junit/4.13.2/junit-4.13.2.jar
verify_download org/hamcrest/hamcrest-core/1.3/hamcrest-core-1.3.jar
if [[ "$VERIFY_MODE" == --prepare ]]; then
  java -cp "$VERIFY_CACHE/lib/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler -version
  printf "Dependencies ready: %s/lib\n" "$VERIFY_CACHE"
  exit 0
fi
VERIFY_CLASSPATH="$VERIFY_CACHE/lib/kotlin-stdlib-2.2.0.jar:$VERIFY_CACHE/lib/annotations-23.0.0.jar:$VERIFY_CACHE/lib/json-20240303.jar:$VERIFY_CACHE/lib/junit-4.13.2.jar:$VERIFY_CACHE/lib/hamcrest-core-1.3.jar"
VERIFY_SOURCES=()
VERIFY_TEST_CLASSES=()
shopt -s nullglob
VERIFY_OUTPUT="$(mktemp -d "$VERIFY_CACHE/runs/compile.XXXXXX")"
if [[ "$VERIFY_MODE" == --compile-android ]]; then
  if [[ ! -f "${FFMPEGPP_ANDROID_JAR:-}" ]]; then
    printf "Set FFMPEGPP_ANDROID_JAR to an existing official platform android.jar.\n" >&2
    exit 2
  fi
  VERIFY_CLASSPATH="$FFMPEGPP_ANDROID_JAR:$VERIFY_CLASSPATH"
  for VERIFY_NAME in HyperOsIsland LiveUpdateNotifications ColorOsFluidCloud ColorOsIntentPayload XiaomiIslandPayload XiaomiIslandPresentation; do
    VERIFY_SOURCES+=("$VERIFY_SOURCE_DIR/$VERIFY_NAME.kt")
  done
  if [[ -n "${FFMPEGPP_FLUTTER_JAR:-}" || -n "${FFMPEGPP_ANDROIDX_CORE_JAR:-}" ]]; then
    if [[ ! -f "${FFMPEGPP_FLUTTER_JAR:-}" || ! -f "${FFMPEGPP_ANDROIDX_CORE_JAR:-}" ]]; then
      printf "MainActivity compilation needs both FFMPEGPP_FLUTTER_JAR and FFMPEGPP_ANDROIDX_CORE_JAR.\n" >&2
      exit 2
    fi
    VERIFY_CLASSPATH="$FFMPEGPP_FLUTTER_JAR:$FFMPEGPP_ANDROIDX_CORE_JAR:$VERIFY_CLASSPATH"
    VERIFY_SOURCES+=("$VERIFY_SOURCE_DIR/MainActivity.kt")
  fi
  if [[ -n "${FFMPEGPP_ANDROID_EXTRA_CLASSPATH:-}" ]]; then
    VERIFY_CLASSPATH="$FFMPEGPP_ANDROID_EXTRA_CLASSPATH:$VERIFY_CLASSPATH"
  fi
  # Compile-only placeholders, not the app's generated or packaged configuration.
  cat > "$VERIFY_OUTPUT/BuildConfig.kt" <<'KOTLIN'
package com.ffmpegpp.ffmpegpp_gui
internal object BuildConfig {
    const val DEBUG = false
    const val OPPO_FLUID_CLOUD_INTENT_NAME = ""
    const val OPPO_FLUID_CLOUD_LAUNCHER_SERVICE_ID = ""
    const val OPPO_FLUID_CLOUD_SERVICE_ID = ""
    const val OPPO_FLUID_CLOUD_LEGACY_ICON_URL = ""
}
KOTLIN
  VERIFY_SOURCES+=("$VERIFY_OUTPUT/BuildConfig.kt")
else
  for VERIFY_NAME in ColorOsIntentPayload XiaomiIslandPayload XiaomiIslandPresentation; do
    [[ ! -f "$VERIFY_SOURCE_DIR/$VERIFY_NAME.kt" ]] || VERIFY_SOURCES+=("$VERIFY_SOURCE_DIR/$VERIFY_NAME.kt")
  done
  for VERIFY_TEST_FILE in "$VERIFY_TEST_DIR"/*PayloadTest.kt "$VERIFY_TEST_DIR"/*PresentationTest.kt; do
    VERIFY_SOURCES+=("$VERIFY_TEST_FILE")
    VERIFY_CLASS="${VERIFY_TEST_FILE##*/}"
    VERIFY_TEST_CLASSES+=("com.ffmpegpp.ffmpegpp_gui.${VERIFY_CLASS%.kt}")
  done
  if (( ${#VERIFY_TEST_CLASSES[@]} == 0 )); then
    printf "No payload/presentation JUnit tests found in %s\n" "$VERIFY_TEST_DIR" >&2
    exit 2
  fi
fi
java -cp "$VERIFY_CACHE/lib/*" org.jetbrains.kotlin.cli.jvm.K2JVMCompiler \
  -no-stdlib -no-reflect -jvm-target 17 -classpath "$VERIFY_CLASSPATH" \
  -d "$VERIFY_OUTPUT" "${VERIFY_SOURCES[@]}"
printf "Kotlin compilation passed: %s\n" "$VERIFY_OUTPUT"
if [[ "$VERIFY_MODE" == --jvm ]]; then
  java -cp "$VERIFY_OUTPUT:$VERIFY_CLASSPATH" org.junit.runner.JUnitCore "${VERIFY_TEST_CLASSES[@]}"
fi
