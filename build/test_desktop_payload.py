#!/usr/bin/env python3
"""Regression coverage for desktop payload accounting and safe symbol removal."""
import ctypes
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

from desktop_payload import inventory, prepare_payload


class DesktopPayloadTest(unittest.TestCase):
    def test_inventory_counts_symlinks_once_and_groups_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name, size in {"bin/ffmpegpp_qt": 31, "lib/libQt6Core.so.6": 41,
                               "lib/libicu.so.76": 53, "sources/media/ffmpeg.tar.xz": 67,
                               "licenses/media/COPYING": 71, "bin/avcodec-62.dll": 83,
                               "bin/plugins/imageformats/qjpeg.dll": 97}.items():
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"x" * size)
            (root / "lib/libQt6Core.so").symlink_to("libQt6Core.so.6")
            result = inventory(root)
            self.assertEqual(result["file_count"], 7)
            self.assertEqual(result["symlink_count"], 1)
            self.assertEqual(result["total_bytes"], 443)
            self.assertEqual(result["categories"]["corresponding_sources"], 67)
            self.assertEqual(result["categories"]["licenses"], 71)
            self.assertEqual(result["categories"]["qt_plugins"], 97)

    def test_escaping_and_dangling_symlinks_are_rejected(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bundle = root / "bundle"
            bundle.mkdir()
            (root / "private").write_text("keep")
            link = bundle / "outside"
            link.symlink_to("../private")
            with self.assertRaisesRegex(ValueError, "escapes"):
                prepare_payload(bundle, release=True, strip_tool="unused")
            self.assertEqual((root / "private").read_text(), "keep")
            link.unlink()
            link.symlink_to("missing")
            with self.assertRaises(FileNotFoundError):
                inventory(bundle)

    def test_release_rejects_development_artifacts_without_deleting_them(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("ffmpegpp.pdb", "library.a", "CMakeCache.txt"):
                (root / name).write_text("keep")
            with self.assertRaisesRegex(ValueError, "development artifacts"):
                prepare_payload(root, release=True)
            self.assertEqual(len(list(root.iterdir())), 3)
            self.assertEqual(len(prepare_payload(root, release=False)["development_artifacts"]), 3)

    def test_debug_payload_cannot_be_stripped(self):
        with tempfile.TemporaryDirectory() as directory:
            with self.assertRaisesRegex(ValueError, "release payload"):
                prepare_payload(Path(directory), release=False, strip_tool="unused")

    def test_notices_and_corresponding_sources_are_preserved(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            for name in ("sources/media/fixture.a", "licenses/CMakeCache.txt"):
                path = root / name
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(b"\x7fELFverbatim")
            result = prepare_payload(root, release=True, strip_tool="must-not-run")
            self.assertEqual(result["elf_files_processed"], 0)
            self.assertEqual(result["stripped_bytes"], 0)
            self.assertEqual((root / "sources/media/fixture.a").read_bytes(), b"\x7fELFverbatim")

    def test_duplicate_report_does_not_change_loader_paths(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            (root / "one.dll").write_bytes(b"x" * 65536)
            (root / "two.dll").write_bytes(b"x" * 65536)
            (root / "three.dll").write_bytes(b"y" * 65536)
            result = prepare_payload(root, release=True)
            self.assertEqual(result["duplicate_files"], [{"paths": ["one.dll", "two.dll"],
                                                          "bytes_each": 65536, "duplicate_bytes": 65536}])
            self.assertEqual(len(list(root.iterdir())), 3)

    def test_report_stays_outside_payload(self):
        script = Path(__file__).with_name("desktop_payload.py")
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bundle = root / "bundle"
            bundle.mkdir()
            result = subprocess.run([sys.executable, script, "--bundle", bundle, "--report", bundle / "size.json"],
                                    capture_output=True)
            self.assertNotEqual(result.returncode, 0)
            report = root / "size.json"
            subprocess.run([sys.executable, script, "--bundle", bundle, "--report", report], check=True, capture_output=True)
            self.assertEqual(json.loads(report.read_text())["total_bytes"], 0)

    @unittest.skipUnless(sys.platform.startswith("linux") and shutil.which("cc") and shutil.which("strip"),
                         "native Linux compiler and strip are required")
    def test_real_elf_stripping_preserves_execution_exports_and_sources(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            bundle = root / "bundle"
            bundle.mkdir()
            source = root / "fixture.c"
            source.write_text('#include <stdio.h>\nint payload_add(int a, int b) { return a + b; }\n'
                              'int main(void) { puts("payload-ok"); return 0; }\n')
            original = root / "original"
            subprocess.run(["cc", "-g", source, "-o", original], check=True)
            executable = bundle / "application"
            shutil.copy2(original, executable)
            library = bundle / "libfixture.so.1"
            subprocess.run(["cc", "-g", "-shared", "-fPIC", source, "-o", library], check=True)
            (bundle / "libfixture.so").symlink_to(library.name)
            original_bytes = original.read_bytes()
            result = prepare_payload(bundle, release=True, strip_tool=shutil.which("strip"))
            self.assertGreater(result["stripped_bytes"], 0)
            self.assertEqual(result["elf_files_processed"], 2)
            self.assertEqual(subprocess.check_output([executable], text=True).strip(), "payload-ok")
            self.assertEqual(ctypes.CDLL(str(library)).payload_add(3, 7), 10)
            self.assertTrue((bundle / "libfixture.so").is_symlink())
            self.assertEqual(original.read_bytes(), original_bytes)


if __name__ == "__main__":
    unittest.main()
