#!/usr/bin/env bash
# Assemble a self-contained arm64 APK from the current native distribution.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$SCRIPT_DIR/env.sh"
source "$SCRIPT_DIR/gradle_retry.sh"
JNI_DIR="$FFMPEGPP_ROOT/android/app/src/main/jniLibs/arm64-v8a"
DIST="$FFMPEGPP_CACHE/dist"
for lib in libffmpegpp.so libffmpeg.so libffprobe.so; do
    if [ ! -s "$DIST/$lib" ]; then
        echo "Missing $DIST/$lib. Run build/android/build_ffmpeg.sh first." >&2
        exit 1
    fi
done
for symbol in Java_com_ffmpegpp_ffmpegpp_1gui_NativeTransport_send plugin_capabilities plugin_set_root plugin_invoke; do
    grep -aqF "$symbol" "$DIST/libffmpegpp.so" || { echo "Backend missing $symbol. Rebuild native libraries." >&2; exit 1; }
done
if grep -aqF 'WAMR is unavailable in this backend build' "$DIST/libffmpegpp.so" ||
   ! grep -aqF 'h264_mediacodec' "$DIST/libffmpeg.so"; then
    echo 'WAMR and H.264 MediaCodec support are required.' >&2
    exit 1
fi
mkdir -p "$JNI_DIR"
cp "$DIST"/{libffmpegpp,libffmpeg,libffprobe}.so "$JNI_DIR/"
cd "$FFMPEGPP_ROOT/android"
case "${1:-release}" in
    debug) variant=Debug; shift ;;
    release) variant=Release; if [[ $# -gt 0 ]]; then shift; fi ;;
    -*) variant=Release ;;
    *) echo 'Usage: build_apk.sh [debug|release] [gradle options]' >&2; exit 2 ;;
esac
ffmpegpp_gradle_retry ./gradlew ":app:assemble$variant" "$@"
apk="$PWD/app/build/outputs/apk/${variant,,}/app-${variant,,}.apk"
# Check the packaged artifacts, including the names used by JNI and notifications.
python3 - "$apk" <<'PYTHON'
import json
import sys
from pathlib import Path
from zipfile import ZipFile

apk = Path(sys.argv[1])
assets = Path("app/src/main/assets")
with ZipFile(apk) as archive:
    dex = [item for item in archive.infolist() if item.filename.startswith("classes") and item.filename.endswith(".dex")]
    if not any(b"Lcom/ffmpegpp/ffmpegpp_gui/NativeTransport;" in archive.read(item) for item in dex):
        raise SystemExit("Missing or renamed NativeTransport JNI bridge in APK")
    table = archive.read("resources.arsc")
    if not any("ic_notification".encode(codec) in table for codec in ("utf-8", "utf-16-le")):
        raise SystemExit("Missing notification icon in APK resource table")
    # The exported SDK also includes its examples and self-tests.
    sdk_index = assets / "plugin_sdk/files.json"
    for path in ["files.json", *json.loads(sdk_index.read_text(encoding="utf-8"))]:
        name = "plugin_sdk/" + path.replace("/", "__")
        if archive.read("assets/" + name) != (assets / name).read_bytes():
            raise SystemExit(f"Altered SDK asset in APK: {name}")
    for notice in ("plugin_sdk/LICENSE", "licenses/THIRD_PARTY_NOTICES.md", "licenses/Apache-2.0.txt",
                   "licenses/nanohttpd.txt", "licenses/nlohmann-json.txt", "licenses/miniz.txt", "licenses/LICENSE-WAMR"):
        asset = assets / notice
        if not asset.stat().st_size or archive.read("assets/" + notice) != asset.read_bytes():
            raise SystemExit(f"Missing or altered license in APK: {notice}")
    for name in ("libffmpegpp.so", "libffmpeg.so", "libffprobe.so"):
        entry = f"lib/arm64-v8a/{name}"
        if entry not in archive.namelist() or not archive.getinfo(entry).file_size:
            raise SystemExit(f"Missing or empty APK payload: {entry}")
    print(f"APK size: {apk.stat().st_size:,} bytes (packaged DEX: {sum(item.compress_size for item in dex):,} bytes)")
PYTHON
echo "APK: $apk"
