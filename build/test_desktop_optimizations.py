#!/usr/bin/env python3
"""Validate release-only flags and runtime exports with a small native project."""
import ctypes
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


@unittest.skipUnless(sys.platform.startswith("linux") and all(shutil.which(name) for name in ("cmake", "c++", "nm")),
                     "native Linux C++ build tools are required")
class DesktopOptimizationTest(unittest.TestCase):
    def exercise(self, config, enabled):
        with tempfile.TemporaryDirectory(prefix="ffmpegpp-optimization-test-") as directory:
            root = Path(directory)
            module = Path(__file__).with_name("desktop_optimizations.cmake").resolve().as_posix()
            (root / "CMakeLists.txt").write_text(
                'cmake_minimum_required(VERSION 3.21)\nproject(PayloadOptimization LANGUAGES C CXX)\n'
                'set(CMAKE_EXPORT_COMPILE_COMMANDS ON)\n'
                'add_library(ffmpegpp SHARED backend.cpp)\n'
                'add_library(ffmpegpp_app STATIC app.cpp)\n'
                'add_executable(ffmpegpp_qt main.cpp)\n'
                'target_link_libraries(ffmpegpp_qt PRIVATE ffmpegpp_app ffmpegpp)\n'
                f'include("{module}")\n')
            (root / "backend.cpp").write_text('extern "C" int payload_api() { return 17; }\n')
            (root / "app.cpp").write_text(
                'extern "C" int payload_api();\n'
                'extern "C" __attribute__((noinline)) int unused_payload() { return 91; }\n'
                'int app_value() { return payload_api(); }\n')
            (root / "main.cpp").write_text('int app_value();\nint main() { return app_value() == 17 ? 0 : 1; }\n')
            build = root / "build"
            subprocess.run(["cmake", "-S", root, "-B", build, f"-DCMAKE_BUILD_TYPE={config}",
                            f"-DFFMPEGPP_OPTIMIZE_DESKTOP_RELEASE={'ON' if enabled else 'OFF'}"],
                           check=True, capture_output=True)
            commands = json.loads((build / "compile_commands.json").read_text())
            for entry in commands:
                self.assertEqual("-ffunction-sections" in entry["command"], enabled and config in ("Release", "MinSizeRel"))
                self.assertEqual("-fvisibility-inlines-hidden" in entry["command"], enabled and config in ("Release", "MinSizeRel"))
            subprocess.run(["cmake", "--build", build, "--parallel", "2"], check=True, capture_output=True)
            subprocess.run([build / "ffmpegpp_qt"], check=True)
            self.assertEqual(ctypes.CDLL(str(build / "libffmpegpp.so")).payload_api(), 17)
            symbols = subprocess.check_output(["nm", build / "ffmpegpp_qt"], text=True)
            self.assertEqual(" unused_payload" in symbols, not (enabled and config in ("Release", "MinSizeRel")))

    def test_release_removes_unreferenced_code_and_keeps_api(self):
        self.exercise("Release", True)

    def test_debug_flags_and_symbols_are_unchanged(self):
        self.exercise("Debug", True)

    def test_release_optimization_can_be_disabled(self):
        self.exercise("Release", False)

    def test_minimum_size_release_uses_the_same_link_safety(self):
        self.exercise("MinSizeRel", True)


@unittest.skipUnless(sys.platform.startswith("linux") and shutil.which("bash"), "Linux shell is required")
class DesktopBuildControlTest(unittest.TestCase):
    def exercise(self, setting):
        with tempfile.TemporaryDirectory(prefix="ffmpegpp-build-control-") as directory:
            root = Path(directory)
            commands = root / "commands.log"
            commands.touch()
            binaries = root / "bin"
            binaries.mkdir()
            for name in ("cmake", "ctest", "python3"):
                tool = binaries / name
                tool.write_text('#!/bin/sh\nprintf "%s\\n" "$0 $*" >> "$BUILD_COMMAND_LOG"\n')
                tool.chmod(0o755)
            env = dict(os.environ, PATH=str(binaries) + os.pathsep + os.environ["PATH"],
                       BUILD_COMMAND_LOG=str(commands), FFMPEGPP_DESKTOP_TESTS=setting,
                       FFMPEGPP_DESKTOP_BUILD_DIR=str(root / "build"),
                       FFMPEGPP_DESKTOP_STAGE=str(root / "stage"),
                       FFMPEGPP_DESKTOP_EVIDENCE=str(root / "evidence"))
            script = Path(__file__).resolve().parent / "build_desktop.sh"
            result = subprocess.run(["bash", script, "linux"], env=env, capture_output=True, text=True)
            return result, commands.read_text()

    def test_compile_only_skips_test_targets_ctest_and_runtime_smoke(self):
        result, commands = self.exercise("OFF")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("-DBUILD_TESTING=OFF -DFFMPEGPP_BUILD_TESTS=OFF", commands)
        self.assertIn("--target ffmpegpp_qt", commands)
        self.assertNotIn("/ctest ", commands)
        self.assertNotIn("--smoke", commands)
        self.assertIn("--install", commands)
        self.assertIn("desktop_payload.py", commands)

    def test_local_verification_remains_available(self):
        result, commands = self.exercise("ON")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("-DBUILD_TESTING=ON -DFFMPEGPP_BUILD_TESTS=ON", commands)
        self.assertIn("/ctest ", commands)
        self.assertIn("--smoke", commands)

    def test_invalid_test_mode_stops_before_configuring(self):
        result, commands = self.exercise("invalid")
        self.assertEqual(result.returncode, 2)
        self.assertEqual(commands, "")


if __name__ == "__main__":
    unittest.main()
