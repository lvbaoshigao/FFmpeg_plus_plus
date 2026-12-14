#!/usr/bin/env bash
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
if [[ "${1:-}" == android || "${1:-}" == all ]]; then shift; fi
bash "$SCRIPT_DIR/android/build_ffmpeg.sh"
bash "$SCRIPT_DIR/android/build_apk.sh" "$@"
