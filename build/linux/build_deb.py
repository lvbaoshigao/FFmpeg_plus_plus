#!/usr/bin/env python3
"""Build a Linux .deb from an already verified relocatable bundle."""

from __future__ import annotations

import argparse
import re
import shutil
import stat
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


def installed_size_kib(root: Path) -> int:
    # Package-manager metadata uses apparent KiB, counting symlink entries
    # themselves. Following every versioned .so link counts the same library
    # repeatedly and substantially overstates the installed application size.
    total = 0
    for path in root.rglob("*"):
        if path.relative_to(root).parts[0] == "DEBIAN":
            continue
        info = path.lstat()
        total += max(1, (info.st_size + 1023) // 1024) if stat.S_ISREG(info.st_mode) else 1
    return total


def build_deb(bundle: Path, *, version: str, arch: str, output: Path, icon: Path | None) -> None:
    if arch not in ARCHITECTURES:
        raise ValueError(f"unsupported Linux architecture: {arch}")
    if not VERSION_RE.fullmatch(version):
        raise ValueError(f"invalid Debian version: {version!r}")
    for relative in ("bin/ffmpegpp_qt", "bin/qt.conf", "lib/ffmpegpp/libffmpegpp.so",
                     "lib/ffmpegpp/qt/plugins/platforms/libqoffscreen.so",
                     "lib/ffmpegpp/qt/plugins/platforms/libqxcb.so",
                     "lib/ffmpegpp/qt/plugins/tls/libqopensslbackend.so"):
        if not (bundle / relative).is_file():
            raise FileNotFoundError(f"bundle is missing {relative}")
    for relative in ("bin/ffmpegpp_qt",):
        if not (bundle / relative).stat().st_mode & 0o111:
            raise ValueError(f"bundle program is not executable: {relative}")
    if icon is None:
        icon = Path(__file__).resolve().parents[2] / "docs/public/images/app-icon.png"
    if not icon.is_file():
        raise FileNotFoundError(f"icon does not exist: {icon}")

    output.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="ffmpegpp-deb-") as temporary:
        root = Path(temporary) / "root"
        opt = root / "opt" / "ffmpegplusplus"
        shutil.copytree(bundle, opt, symlinks=True)
        _write(
            root / "usr" / "bin" / "ffmpegplusplus",
            "#!/bin/sh\nexec /opt/ffmpegplusplus/bin/ffmpegpp_qt \"$@\"\n",
            0o755,
        )
        _write(
            root / "usr" / "share" / "applications" / "ffmpegplusplus.desktop",
            """[Desktop Entry]
Name=FFmpeg++
Comment=Advanced video/image/audio processing tool
Exec=/usr/bin/ffmpegplusplus %F
TryExec=/usr/bin/ffmpegplusplus
Icon=ffmpegplusplus
StartupNotify=true
StartupWMClass=FFmpeg++
Terminal=false
Type=Application
Categories=AudioVideo;Video;
""",
        )
        if icon is not None:
            destination = root / "usr" / "share" / "icons" / "hicolor" / "256x256" / "apps" / "ffmpegplusplus.png"
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(icon, destination)
        fallback = root / "usr" / "share" / "pixmaps" / "ffmpegplusplus.png"
        fallback.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(icon, fallback)
        # Keep existing shell launchers working across the package rename.
        (root / "usr/bin/ffmpegpp").symlink_to("ffmpegplusplus")
        refresh = "#!/bin/sh\nset -e\nif command -v gtk-update-icon-cache >/dev/null 2>&1; then gtk-update-icon-cache -q -t -f /usr/share/icons/hicolor || true; fi\nif command -v update-desktop-database >/dev/null 2>&1; then update-desktop-database -q /usr/share/applications || true; fi\nexit 0\n"
        _write(root / "DEBIAN/postinst", refresh, 0o755)
        _write(root / "DEBIAN/postrm", refresh, 0o755)
        _write(
            root / "DEBIAN/control",
            f"""Package: ffmpegplusplus
Replaces: ffmpegpp
Breaks: ffmpegpp
Version: {version}
Architecture: {ARCHITECTURES[arch]}
Maintainer: lvbaoshigao <noreply@github.com>
Description: FFmpeg++ Qt desktop node editor
 A Qt desktop editor for media processing graphs and FPPX documents.
Depends: libc6, libstdc++6, libgcc-s1, ffmpeg
Section: video
Priority: optional
Installed-Size: {installed_size_kib(root)}
""",
        )
        subprocess.run(
            ["dpkg-deb", "--root-owner-group", "-Zxz", "-z6", "--uniform-compression",
             "--build", str(root), str(output)],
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
