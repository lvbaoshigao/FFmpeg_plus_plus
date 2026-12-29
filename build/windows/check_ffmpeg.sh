#!/usr/bin/env bash
set -euo pipefail
RUNTIME="$(cd "$1" && pwd)"
export PATH="$RUNTIME/bin:$PATH"
FFMPEG="$RUNTIME/bin/ffmpeg.exe"
FFPROBE="$RUNTIME/bin/ffprobe.exe"
# Resolve dependencies using only the shipped runtime and the OS.
"$FFMPEG" -hide_banner -version
"$FFPROBE" -hide_banner -version
codecs="$("$FFMPEG" -hide_banner -encoders 2>/dev/null)"
for codec in libx264 libx265 libmp3lame libopus aac; do
  grep -qw "$codec" <<< "$codecs" || { echo "Required encoder missing: $codec" >&2; exit 1; }
done
TEST="$(mktemp -d)"
trap 'rm -rf "$TEST"' EXIT
"$FFMPEG" -v error -f lavfi -i testsrc2=size=64x64:rate=4 -frames:v 2 -c:v libx264 "$TEST/h264.mp4"
"$FFPROBE" -v error -show_entries stream=codec_name -of csv=p=0 "$TEST/h264.mp4" | grep -q h264
"$FFMPEG" -v error -i "$TEST/h264.mp4" -frames:v 1 -vf crop=32:32:0:0,scale=64:64 "$TEST/frame.png"
"$FFMPEG" -v error -f lavfi -i testsrc2=size=64x64:rate=4 -frames:v 1 -c:v libx265 -preset ultrafast "$TEST/hevc.mp4"
"$FFPROBE" -v error -show_entries stream=codec_name -of csv=p=0 "$TEST/hevc.mp4" | grep -q hevc
"$FFMPEG" -v error -f lavfi -i anullsrc=r=48000:cl=mono -t 0.1 -c:a libmp3lame "$TEST/silence.mp3"
"$FFMPEG" -v error -f lavfi -i anullsrc=r=48000:cl=mono -t 0.1 -c:a libopus "$TEST/silence.opus"
# Limit the media runtime, separate from Qt and the corresponding sources.
bytes="$(du -sb "$RUNTIME/bin" | cut -f1)"
(( bytes <= 180 * 1024 * 1024 )) || { echo "Media runtime exceeds 180 MiB: $bytes" >&2; exit 1; }
echo "Windows media smoke passed, runtime bytes=$bytes"
