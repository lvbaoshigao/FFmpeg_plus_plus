#!/usr/bin/env bash
# Run inside the MSYS2 UCRT64 shell. Distribute exact codec sources with tools.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
CACHE="$(cygpath -u "$FFMPEGPP_MEDIA_CACHE")"
OUT="$CACHE/runtime"
SRC="$CACHE/sources"
WORK="$CACHE/work"
PREFIX="$WORK/prefix"
JOBS="$(nproc)"
TESTS="${FFMPEGPP_DESKTOP_TESTS:-ON}"
case "$TESTS" in ON|OFF) ;; *) echo 'FFMPEGPP_DESKTOP_TESTS must be ON or OFF' >&2; exit 2 ;; esac
mkdir -p "$SRC"
fetch_source() {
  local name="$1" digest="$2" file="$SRC/$1"
  shift 2
  if ! printf '%s  %s\n' "$digest" "$file" | sha256sum --check --status 2>/dev/null; then
    local downloaded=false
    for url in "$@"; do
      if curl --fail --location --retry 3 --connect-timeout 30 --max-time 300 "$url" -o "$file.part" &&
         printf '%s  %s\n' "$digest" "$file.part" | sha256sum --check --status; then
        mv "$file.part" "$file"
        downloaded=true
        break
      fi
      rm -f "$file.part"
    done
    [[ "$downloaded" == true ]] || { echo "Source download failed: $name" >&2; exit 1; }
  fi
  tar -tf "$file" > /dev/null
}
# Cache hits always verify file integrity. Native tests can be disabled for CI.
if [[ -s "$OUT/manifest.sha256" ]]; then
  if (cd "$OUT" && sha256sum --check --status manifest.sha256) &&
     { [[ "$TESTS" == OFF ]] || bash "$ROOT/build/windows/check_ffmpeg.sh" "$OUT"; }; then
    echo 'Reusing verified Windows FFmpeg runtime'
    exit 0
  fi
fi
fetch_source ffmpeg-8.0.2.tar.xz 5d16962332603c427b3d0887fc12b9166d6ee2cb1108b1865dd2d5eb06a09505 https://ffmpeg.org/releases/ffmpeg-8.0.2.tar.xz
fetch_source x264.tar.gz d0967a1348c85dfde363bb52610403be898171493100561efa0dd05d5fd1ae50 https://code.videolan.org/videolan/x264/-/archive/0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee/x264-0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee.tar.gz \
  https://github.com/mirror/x264/archive/0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee/x264-0480cb05fa188d37ae87e8f4fd8f1aea3711f7ee.tar.gz
fetch_source x265.tar.gz 663531f341c5389f460d730e62e10a4fcca3428ca2ca109693867bc5fe2e2807 https://bitbucket.org/multicoreware/x265_git/downloads/x265_3.6.tar.gz
fetch_source lame.tar.gz ddfe36cab873794038ae2c1210557ad34857a4b6bdc515785d1da9e175b1da1e https://downloads.sourceforge.net/project/lame/lame/3.100/lame-3.100.tar.gz
fetch_source opus.tar.gz 65c1d2f78b9f2fb20082c38cbe47c951ad5839345876e46941612ee87f9a7ce1 https://github.com/xiph/opus/releases/download/v1.5.2/opus-1.5.2.tar.gz
# Only owned disposable compilation directories are replaced.
rm -rf "$WORK" "$OUT"
mkdir -p "$PREFIX" "$OUT/bin" "$OUT/licenses/media" "$OUT/sources/media"
for name in x264 x265 lame opus ffmpeg; do
  mkdir -p "$WORK/$name"
  archive="$SRC/$name.tar.gz"
  [[ "$name" != ffmpeg ]] || archive="$SRC/ffmpeg-8.0.2.tar.xz"
  tar -xf "$archive" -C "$WORK/$name" --strip-components=1
  cp "$archive" "$OUT/sources/media/"
done
export PKG_CONFIG_PATH="$PREFIX/lib/pkgconfig"
export CFLAGS='-Os -ffunction-sections -fdata-sections'
export CXXFLAGS="$CFLAGS"
export LDFLAGS='-static-libgcc -static-libstdc++ -Wl,--gc-sections'
cd "$WORK/x264"
./configure --prefix="$PREFIX" --host=x86_64-w64-mingw32 --enable-static --disable-cli --disable-opencl \
  --enable-win32thread --extra-cflags="$CFLAGS"
make -j"$JOBS"
make install
cmake -S "$WORK/x265/source" -B "$WORK/x265-build" -G Ninja \
  -DCMAKE_BUILD_TYPE=MinSizeRel -DCMAKE_INSTALL_PREFIX="$PREFIX" \
  -DENABLE_SHARED=OFF -DENABLE_CLI=OFF -DENABLE_ASSEMBLY=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
  -DCMAKE_C_FLAGS="$CFLAGS" -DCMAKE_CXX_FLAGS="$CXXFLAGS"
cmake --build "$WORK/x265-build" --parallel "$JOBS"
cmake --install "$WORK/x265-build"
cd "$WORK/lame"
./configure --host=x86_64-w64-mingw32 --prefix="$PREFIX" --disable-shared --enable-static --disable-frontend --disable-decoder --disable-nasm
make -j"$JOBS"
make install
cd "$WORK/opus"
./configure --host=x86_64-w64-mingw32 --prefix="$PREFIX" --disable-shared --enable-static --disable-doc --disable-extra-programs
make -j"$JOBS"
make install
cd "$WORK/ffmpeg"
# Shared FFmpeg DLLs avoid duplicate codec code in ffmpeg and ffprobe.
# GPL codecs run in these independent programs. Nonfree codecs are excluded.
set -- --prefix="$OUT" --target-os=mingw32 --arch=x86_64 --disable-autodetect \
  --enable-gpl --disable-nonfree --enable-shared --disable-static \
  --disable-ffplay --disable-doc --disable-debug --enable-small --optflags=-Os \
  --enable-libx264 --enable-libx265 --enable-libmp3lame --enable-libopus \
  --enable-mediafoundation --enable-d3d11va --enable-dxva2 \
  --pkg-config-flags=--static --extra-cflags="-I$PREFIX/include $CFLAGS" \
  --extra-ldflags="-L$PREFIX/lib $LDFLAGS" --extra-libs=-lstdc++ --ld=g++
./configure "$@"
make -j"$JOBS"
make install
rm -rf "$OUT/include" "$OUT/lib" "$OUT/share"
strip --strip-unneeded "$OUT/bin/"*.exe "$OUT/bin/"*.dll
# Copy compiler runtime DLLs only when the linker actually imported them.
while true; do
  copied=false
  while read -r dependency; do
    file="/ucrt64/bin/$dependency"
    if [[ -f "$file" && ! -f "$OUT/bin/$dependency" ]]; then
      cp "$file" "$OUT/bin/"
      copied=true
    fi
  done < <(find "$OUT/bin" -type f \( -name '*.dll' -o -name '*.exe' \) -exec objdump -p {} \; | awk '/DLL Name:/ {print $3}' | sort -u)
  [[ "$copied" == true ]] || break
done
cp "$WORK/ffmpeg/COPYING.GPLv2" "$WORK/ffmpeg/LICENSE.md" "$OUT/licenses/media/"
cp "$WORK/x264/COPYING" "$OUT/licenses/media/x264-GPL.txt"
cp "$WORK/x265/COPYING" "$OUT/licenses/media/x265-GPL.txt"
cp "$WORK/lame/COPYING" "$OUT/licenses/media/lame-LGPL.txt"
cp "$WORK/opus/COPYING" "$OUT/licenses/media/opus-BSD.txt"
cp -R /ucrt64/share/licenses/ "$OUT/licenses/media/toolchain"
cp "$ROOT/build/windows/build_ffmpeg.sh" "$ROOT/build/windows/check_ffmpeg.sh" "$OUT/sources/media/"
{
  printf 'FFmpeg 8.0.2, GPL version 2 or later. Independent command-line programs.\n'
  printf 'The project license restrictions do not apply to these components.\n'
  printf 'Corresponding codec sources and build scripts are in sources/media.\n'
  printf 'Build configuration\n'
  printf '%q ' "$@"
  printf '\nCompiler\n'
  gcc --version | head -1
  pacman -Q mingw-w64-ucrt-x86_64-gcc mingw-w64-ucrt-x86_64-crt
} > "$OUT/licenses/media/BUILD.txt"
if [[ "$TESTS" == ON ]]; then bash "$ROOT/build/windows/check_ffmpeg.sh" "$OUT"; fi
(cd "$OUT" && find bin licenses sources -type f -print0 | sort -z | xargs -0 sha256sum > manifest.sha256)
du -sh "$OUT/bin" "$OUT/sources"
rm -rf "$WORK"
