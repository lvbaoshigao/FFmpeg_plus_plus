#!/usr/bin/env python3
"""Build a Linux .deb from an already verified relocatable bundle."""

from __future__ import annotations

import argparse
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ARCHITECTURES = {"x64": "amd64", "arm64": "arm64"}
VERSION_RE = re.compile(r"^[0-9A-Za-z.+:~-]+$")


def _write(path: Path, content: str, mode: int | None = None) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(content, encoding="utf-8")
    if mode is not None:
        path.chmod(mode)


def build_deb(bundle: Path, *, version: str, arch: str, output: Path, icon: Path | None) -> None:
    if arch not in ARCHITECTURES:
        raise ValueError(f"unsupported Linux architecture: {arch}")
    if not VERSION_RE.fullmatch(version):
        raise ValueError(f"invalid Debian version: {version!r}")
    for relative in ("ffmpegpp_gui", "lib/libffmpegpp.so", "ffmpegpp"):
        if not (bundle / relative).is_file():
            raise FileNotFoundError(f"bundle is missing {relative}")
    for relative in ("ffmpegpp_gui", "ffmpegpp"):
        if not (bundle / relative).stat().st_mode & 0o111:
            raise ValueError(f"bundle program is not executable: {relative}")
    if icon is not None and not icon.is_file():
        raise FileNotFoundError(f"icon does not exist: {icon}")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ffmpegpp-deb-") as temporary:
        root = Path(temporary) / "root"
        opt = root / "opt" / "ffmpegpp"
        shutil.copytree(bundle, opt, symlinks=True)
        _write(
            root / "DEBIAN" / "control",
            f"""Package: ffmpegpp
Version: {version}
Architecture: {ARCHITECTURES[arch]}
Maintainer: lvbaoshigao <noreply@github.com>
Description: FFmpeg++ - Advanced video/image/audio processing tool
 A desktop application for video, image, and audio processing
 with a node-based pipeline editor and batch processing support.
Depends: libgtk-3-0 | libgtk-3-0t64, ffmpeg
Recommends: libmpv2 | libmpv1
Section: video
Priority: optional
Installed-Size: 25000
""",
        )
        _write(
            root / "usr" / "bin" / "ffmpegpp",
            "#!/bin/sh\nexec /opt/ffmpegpp/ffmpegpp \"$@\"\n",
            0o755,
        )
        _write(
            root / "usr" / "share" / "applications" / "ffmpegpp.desktop",
            """[Desktop Entry]
Name=FFmpeg++
Comment=Advanced video/image/audio processing tool
Exec=/usr/bin/ffmpegpp
Icon=ffmpegpp
Terminal=false
Type=Application
Categories=AudioVideo;Video;Graphics;
""",
        )
        if icon is not None:
            destination = root / "usr" / "share" / "icons" / "hicolor" / "256x256" / "apps" / "ffmpegpp.png"
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(icon, destination)
        subprocess.run(
            ["dpkg-deb", "--root-owner-group", "--build", str(root), str(output)],
            check=True,
        )


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--arch", choices=tuple(ARCHITECTURES), required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--icon", type=Path)
    args = parser.parse_args()
    build_deb(args.bundle, version=args.version, arch=args.arch, output=args.output, icon=args.icon)
    print(f"Built {args.output} ({ARCHITECTURES[args.arch]})")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
