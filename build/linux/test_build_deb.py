#!/usr/bin/env python3
"""Regression tests for package identity, launchers and desktop icon metadata."""
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from build_deb import build_deb


@unittest.skipUnless(shutil.which("dpkg-deb"), "dpkg-deb is unavailable")
class DesktopPackageTest(unittest.TestCase):
    def test_desktop_icon_and_package_identity(self):
        with tempfile.TemporaryDirectory(prefix="ffmpegplusplus-package-test-") as directory:
            root = Path(directory)
            bundle = root / "bundle"
            files = ("bin/ffmpegpp_qt", "bin/qt.conf", "lib/ffmpegpp/libffmpegpp.so",
                     "lib/ffmpegpp/qt/plugins/platforms/libqoffscreen.so",
                     "lib/ffmpegpp/qt/plugins/platforms/libqxcb.so")
            for relative in files:
                target = bundle / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(b"fixture")
            (bundle / "bin/ffmpegpp_qt").chmod(0o755)
            package = root / "ffmpegplusplus.deb"
            build_deb(bundle, version="6.0.0-beta3", arch="x64", output=package, icon=None)
            identity = subprocess.check_output(["dpkg-deb", "-f", package, "Package"], text=True).strip()
            self.assertEqual(identity, "ffmpegplusplus")
            extracted = root / "installed"
            subprocess.run(["dpkg-deb", "--extract", package, extracted], check=True)
            desktop = extracted / "usr/share/applications/ffmpegplusplus.desktop"
            data = desktop.read_text()
            self.assertIn("Icon=ffmpegplusplus\n", data)
            self.assertIn("Exec=/usr/bin/ffmpegplusplus %F\n", data)
            self.assertIn("StartupWMClass=FFmpeg++\n", data)
            if shutil.which("desktop-file-validate"):
                subprocess.run(["desktop-file-validate", desktop], check=True)
            icon = extracted / "usr/share/icons/hicolor/256x256/apps/ffmpegplusplus.png"
            self.assertTrue(icon.read_bytes().startswith(b"\x89PNG\r\n\x1a\n"))
            self.assertEqual(icon.read_bytes(), (extracted / "usr/share/pixmaps/ffmpegplusplus.png").read_bytes())
            launcher = extracted / "usr/bin/ffmpegplusplus"
            self.assertTrue(launcher.stat().st_mode & 0o111)
            self.assertIn("/opt/ffmpegplusplus/bin/ffmpegpp_qt", launcher.read_text())
            self.assertEqual((extracted / "usr/bin/ffmpegpp").readlink(), Path("ffmpegplusplus"))
            controls = root / "control"
            subprocess.run(["dpkg-deb", "--control", package, controls], check=True)
            for name in ("postinst", "postrm"):
                self.assertTrue((controls / name).stat().st_mode & 0o111)
                subprocess.run(["sh", "-n", controls / name], check=True)

    def test_missing_runtime_is_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            with self.assertRaises(FileNotFoundError):
                build_deb(root, version="6.0.0", arch="x64", output=root / "bad.deb", icon=None)


if __name__ == "__main__":
    unittest.main()
