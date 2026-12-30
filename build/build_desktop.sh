#!/usr/bin/env bash
# Build the Qt desktop product through the root CMake project.
# Usage: build/build_desktop.sh [linux|windows|macos] [extra CMake arguments...]
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"
TARGET="${1:-}"
case "$(uname -s)" in
  Linux*) HOST=linux ;;
  MINGW*|MSYS*|CYGWIN*) HOST=windows ;;
  Darwin*) HOST=macos ;;
  *) echo "Unsupported desktop host" >&2; exit 2 ;;
esac
if [ -z "$TARGET" ]; then TARGET="$HOST"; else shift; fi
if [ "$TARGET" != "$HOST" ]; then echo "Run $TARGET builds on a native $TARGET host" >&2; exit 2; fi
BUILD_DIR="${FFMPEGPP_DESKTOP_BUILD_DIR:-$ROOT/.qt-build/continue-desktop-$TARGET}"
STAGE="${FFMPEGPP_DESKTOP_STAGE:-$ROOT/artifacts/qt-resume/continue-08701f64/integration/desktop-$TARGET}"
EVIDENCE="${FFMPEGPP_DESKTOP_EVIDENCE:-$ROOT/artifacts/qt-resume/continue-08701f64/integration/desktop-$TARGET-tests}"
if [ "$TARGET" = windows ]; then
  BUILD_DIR="$(cygpath -u "$BUILD_DIR")"
  STAGE="$(cygpath -u "$STAGE")"
  EVIDENCE="$(cygpath -u "$EVIDENCE")"
  if [[ "${GITHUB_ACTIONS:-}" == true ]]; then
    # Keep Ninja on the x64 toolset validated by setup_msvc.ps1. The plugin SDK
    # independently locates the WASM tools via CLANG.
    : "${FPPX_MSVC_COMPILER:?Run setup_msvc.ps1 before building on Windows}"
    compiler="$(cygpath -m "$FPPX_MSVC_COMPILER")"
    test -f "$compiler" || { echo "Missing MSVC compiler: $compiler" >&2; exit 1; }
    export PATH="$(dirname "$(cygpath -u "$compiler")"):$PATH"
    set -- "$@" "-DCMAKE_C_COMPILER=$compiler" "-DCMAKE_CXX_COMPILER=$compiler"
    if [ "${CMAKE_CXX_COMPILER_LAUNCHER:-}" = sccache ]; then
      # Use per-object debug information for cacheable MSVC Debug builds.
      # Release remains free of debug information. Requires CMake 3.25+ in CI.
      set -- "$@" -DCMAKE_POLICY_DEFAULT_CMP0141=NEW \
        '-DCMAKE_MSVC_DEBUG_INFORMATION_FORMAT=$<$<CONFIG:Debug,RelWithDebInfo>:Embedded>'
    fi
  fi
fi
CONFIG="${FFMPEGPP_BUILD_TYPE:-Release}"
PLUGINS="${FFMPEGPP_DESKTOP_PLUGINS:-ON}"
TESTS="${FFMPEGPP_DESKTOP_TESTS:-ON}"
case "$TESTS" in ON|OFF) ;; *) echo 'FFMPEGPP_DESKTOP_TESTS must be ON or OFF' >&2; exit 2 ;; esac
printf '%s Qt desktop (%s, %s)\n' Configuring "$TARGET" "$CONFIG"
cmake -S "$ROOT" -B "$BUILD_DIR" -G Ninja -DCMAKE_BUILD_TYPE="$CONFIG" \
  -DFFMPEGPP_BUILD_BACKEND=ON -DFFMPEGPP_ENABLE_PLUGINS="$PLUGINS" \
  -DBUILD_TESTING="$TESTS" -DFFMPEGPP_BUILD_TESTS="$TESTS" \
  -DFFMPEGPP_RESUME_ARTIFACTS="$EVIDENCE" -DFFMPEGPP_T3_ARTIFACTS="$EVIDENCE/shell" "$@"
printf '%s Qt desktop (%s, %s)\n' Building "$TARGET" "$CONFIG"
if [ "$TESTS" = ON ]; then
  cmake --build "$BUILD_DIR" --config "$CONFIG" --parallel 2
else
  cmake --build "$BUILD_DIR" --config "$CONFIG" --target ffmpegpp_qt --parallel 2
fi
if [ "$TARGET" = windows ] && [ "$TESTS" = ON ]; then
  # Backend regression executables are in server_cpp/tests; Windows has no RPATH.
  export PATH="$BUILD_DIR/server_cpp:$PATH"
fi
if [ "$TESTS" = ON ]; then
  printf '%s Qt desktop (%s, %s)\n' Testing "$TARGET" "$CONFIG"
  ctest --test-dir "$BUILD_DIR" -C "$CONFIG" --output-on-failure --no-tests=error
fi
printf '%s Qt desktop (%s, %s)\n' Installing "$TARGET" "$CONFIG"
cmake --install "$BUILD_DIR" --config "$CONFIG" --prefix "$STAGE"
prepare_desktop_payload() {
  local payload="$1"
  local arguments=(--bundle "$payload" --report "$EVIDENCE/desktop-size.json")
  case "$CONFIG" in
    Release|MinSizeRel)
      arguments+=(--release)
      if [ "$TARGET" = linux ]; then arguments+=(--strip-tool "${STRIP:-strip}"); fi
      ;;
  esac
  if [ -n "${GITHUB_STEP_SUMMARY:-}" ]; then arguments+=(--summary "$GITHUB_STEP_SUMMARY"); fi
  python3 "$ROOT/build/desktop_payload.py" "${arguments[@]}"
}
case "$TARGET" in
  linux)
    case "$(uname -m)" in x86_64) ARCH=x64 ;; aarch64|arm64) ARCH=arm64 ;; *) exit 2 ;; esac
    prepare_desktop_payload "$STAGE"
    CHECK_ARGS=()
    if [ "$TESTS" = ON ]; then CHECK_ARGS+=(--smoke); fi
    python3 "$ROOT/build/linux/check_bundle.py" --bundle "$STAGE" --arch "$ARCH" \
      --baseline "${FFMPEGPP_LINUX_ABI_BASELINE:-host}" "${CHECK_ARGS[@]}"
    ;;
  windows)
    DEPLOY_MODE=--release
    PLATFORM_PLUGIN=qwindows.dll
    TLS_PLUGIN=qschannelbackend.dll
    if [ "$CONFIG" = Debug ]; then
      DEPLOY_MODE=--debug
      PLATFORM_PLUGIN=qwindowsd.dll
      TLS_PLUGIN=qschannelbackendd.dll
    fi
    if [ -n "${FFMPEGPP_BUNDLED_MEDIA:-}" ]; then
      MEDIA="$(cygpath -u "${FFMPEGPP_BUNDLED_MEDIA:-}")"
      test -s "$MEDIA/bin/ffmpeg.exe" && test -s "$MEDIA/bin/ffprobe.exe"
      cp -R "$MEDIA/bin/." "$STAGE/bin/"
      mkdir -p "$STAGE/licenses/media" "$STAGE/sources/media"
      cp -R "$MEDIA/licenses/media/." "$STAGE/licenses/media/"
      cp -R "$MEDIA/sources/media/." "$STAGE/sources/media/"
    elif [[ "${GITHUB_ACTIONS:-}" == true ]]; then
      echo 'Windows CI must provide the source-built media runtime' >&2
      exit 1
    fi
    windeployqt "$DEPLOY_MODE" --no-translations --dir "$STAGE/bin" "$STAGE/bin/ffmpegpp_qt.exe"
    test -s "$STAGE/bin/platforms/$PLATFORM_PLUGIN" || { echo "Missing $PLATFORM_PLUGIN in staged application" >&2; exit 1; }
    # Use the native Windows certificate store without adding OpenSSL DLLs.
    # Explicit deployment also covers Qt SDKs where windeployqt omits TLS plugins.
    QT_PLUGINS="$(cygpath -u "$(qmake -query QT_INSTALL_PLUGINS)")"
    test -s "$QT_PLUGINS/tls/$TLS_PLUGIN" || { echo 'Missing Qt Schannel TLS backend in SDK' >&2; exit 1; }
    mkdir -p "$STAGE/bin/tls"
    cp "$QT_PLUGINS/tls/$TLS_PLUGIN" "$STAGE/bin/tls/"
    prepare_desktop_payload "$STAGE"
    WINDOWS_DIR="$(cygpath -u "${SYSTEMROOT:-C:/Windows}")"
    if [ "$TESTS" = ON ] && [ -s "$STAGE/bin/ffmpeg.exe" ]; then
      for tool in ffmpeg ffprobe; do
        env PATH="$STAGE/bin:$WINDOWS_DIR/System32:$WINDOWS_DIR" "$STAGE/bin/$tool.exe" -hide_banner -version
      done
    fi
    # An inherited build or Qt SDK path can hide a missing runtime in the installer.
    if [ "$TESTS" = ON ]; then
    for option in --network-check --backend-check --smoke-exit; do
      env -u FFMPEGPP_LIB -u QT_PLUGIN_PATH -u QT_QPA_PLATFORM_PLUGIN_PATH \
        PATH="$STAGE/bin:$WINDOWS_DIR/System32:$WINDOWS_DIR" QT_QPA_PLATFORM=windows \
        "$STAGE/bin/ffmpegpp_qt.exe" "$option"
    done
    fi
    ;;
  macos)
    APP="$STAGE/FFmpeg++.app"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Resources"
    cp "$STAGE/bin/ffmpegpp_qt" "$APP/Contents/MacOS/ffmpegpp_qt"
    if [ -d "$STAGE/bin/translations" ]; then cp -R "$STAGE/bin/translations" "$APP/Contents/Resources/"; fi
    cp "$STAGE/lib/ffmpegpp/libffmpegpp.dylib" "$APP/Contents/Frameworks/"
    /usr/libexec/PlistBuddy -c 'Clear dict' -c 'Add :CFBundleExecutable string ffmpegpp_qt'       -c 'Add :CFBundleIdentifier string org.ffmpegpp.desktop' -c 'Add :CFBundleName string FFmpeg++'       -c 'Add :CFBundlePackageType string APPL' "$APP/Contents/Info.plist"
    # CMake strips build RPATHs at install time. macdeployqt cannot resolve
    # @rpath dependencies through -libpath, so supply the source RPATHs first;
    # macdeployqt then replaces them with the paths inside Contents/Frameworks.
    install_name_tool -add_rpath "$STAGE/lib/ffmpegpp" "$APP/Contents/MacOS/ffmpegpp_qt"
    install_name_tool -add_rpath "$(qmake -query QT_INSTALL_LIBS)" "$APP/Contents/MacOS/ffmpegpp_qt"
    macdeployqt "$APP" -always-overwrite -libpath="$STAGE/lib/ffmpegpp" -codesign=-
    test -s "$APP/Contents/PlugIns/platforms/libqcocoa.dylib" || { echo 'Missing Cocoa platform plugin in application bundle' >&2; exit 1; }
    plutil -lint "$APP/Contents/Info.plist"
    codesign --verify --deep --strict "$APP"
    prepare_desktop_payload "$APP"
    # Check the deployed app without Qt or backend paths inherited from CI.
    if [ "$TESTS" = ON ]; then
    for option in --network-check --backend-check --smoke-exit; do
      env -u FFMPEGPP_LIB -u DYLD_LIBRARY_PATH -u DYLD_FRAMEWORK_PATH \
        -u QT_PLUGIN_PATH -u QT_QPA_PLATFORM_PLUGIN_PATH QT_QPA_PLATFORM=cocoa \
        "$APP/Contents/MacOS/ffmpegpp_qt" "$option"
    done
    fi
    ;;
esac
printf 'Qt desktop installation: %s\n' "$STAGE"
