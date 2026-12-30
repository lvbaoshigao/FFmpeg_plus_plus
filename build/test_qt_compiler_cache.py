#!/usr/bin/env python3
"""Check compiler cache compatibility, checkout identity and exported settings."""
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import qt_compiler_cache as cache


class CompilerCacheTest(unittest.TestCase):
    def test_compatible_builds_share_the_prefix(self):
        arguments = ("ubuntu-22.04-qt6.8.2-Release-pluginsON", "Linux", "X64", "gcc 11.4", "6.8.2")
        self.assertEqual(cache.cache_prefix(*arguments), cache.cache_prefix(*arguments))
        self.assertTrue(cache.cache_prefix(*arguments).endswith("-"))

    def test_toolchain_platform_and_build_modes_have_separate_prefixes(self):
        arguments = ["ubuntu-22.04-qt6.8.2-Release-pluginsON", "Linux", "X64", "gcc 11.4", "6.8.2"]
        baseline = cache.cache_prefix(*arguments)
        for index, replacement in ((0, "ubuntu-22.04-qt6.8.2-Debug-pluginsON"),
                                   (0, "ubuntu-22.04-qt6.8.2-Release-pluginsOFF"),
                                   (1, "macOS"), (2, "ARM64"), (3, "gcc 12.2"), (4, "6.9.0")):
            with self.subTest(index=index, replacement=replacement):
                changed = arguments.copy()
                changed[index] = replacement
                self.assertNotEqual(cache.cache_prefix(*changed), baseline)

    @patch.object(cache, "command_output", side_effect=["gcc 11.4", "g++ 11.4"])
    def test_both_c_and_cpp_compilers_contribute_to_identity(self, command):
        self.assertEqual(cache.compiler_identity({"RUNNER_OS": "Linux"}), "gcc 11.4\ng++ 11.4")
        self.assertEqual(command.call_args_list[0].args, ("cc", "--version"))
        self.assertEqual(command.call_args_list[1].args, ("c++", "--version"))

    @patch.object(cache, "command_output", side_effect=["clang C", "clang C++"])
    def test_explicit_compiler_paths_are_used(self, command):
        cache.compiler_identity({"RUNNER_OS": "macOS", "CC": "/tools/clang", "CXX": "/tools/clang++"})
        self.assertEqual(command.call_args_list[0].args, ("/tools/clang", "--version"))
        self.assertEqual(command.call_args_list[1].args, ("/tools/clang++", "--version"))

    @patch.object(cache, "command_output")
    def test_windows_uses_the_validated_msvc_and_sdk_identity(self, command):
        self.assertEqual(cache.compiler_identity({"RUNNER_OS": "Windows", "FPPX_MSVC_FINGERPRINT": "msvc-sdk"}),
                         "msvc-sdk")
        command.assert_not_called()

    @patch.object(cache, "command_output", side_effect=["6.8.2", "actual-checkout-commit"])
    def test_export_is_bounded_and_uses_actual_checkout_without_unrelated_environment(self, command):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            environment = {"RUNNER_OS": "Windows", "RUNNER_ARCH": "X64", "RUNNER_TEMP": directory,
                           "FPPX_MSVC_FINGERPRINT": "msvc-sdk", "GITHUB_SHA": "workflow-commit",
                           "GITHUB_OUTPUT": str(root / "output"), "GITHUB_ENV": str(root / "environment"),
                           "UNRELATED_PRIVATE_VALUE": "must-never-be-exported"}
            cache.configure("windows-release", environment)
            output = (root / "output").read_text()
            settings = (root / "environment").read_text()
            self.assertIn("revision=actual-checkout-commit\n", output)
            self.assertNotIn("workflow-commit", output)
            self.assertIn("SCCACHE_CACHE_SIZE=512M\n", settings)
            self.assertIn("SCCACHE_IGNORE_SERVER_IO_ERROR=1\n", settings)
            self.assertIn("SCCACHE_GHA_ENABLED=false\n", settings)
            self.assertIn("SCCACHE_IDLE_TIMEOUT=0\n", settings)
            self.assertIn(f"SCCACHE_DIR={(root / 'ffpp-sccache').as_posix()}\n", settings)
            self.assertNotIn("must-never-be-exported", settings + output)
            self.assertEqual(command.call_args_list[-1].args, ("git", "rev-parse", "HEAD"))

    def test_release_and_manual_workflows_share_the_same_cache_scope(self):
        root = Path(__file__).resolve().parents[1]
        marker = "scope: ${{ matrix.os }}-qt6.8.2-${{ matrix.qtArch }}-Release-pluginsON"
        for workflow in ("debug-build.yml", "build-release.yml"):
            source = (root / ".github/workflows" / workflow).read_text()
            self.assertIn(marker, source)
            self.assertIn('FFMPEGPP_DESKTOP_TESTS: "OFF"', source)
        manual = (root / ".github/workflows/debug-build.yml").read_text()
        self.assertIn("hashFiles('.github/actions/qt-compiler-cache/action.yml') != ''", manual)
        self.assertIn("hashFiles('build/qt_compiler_cache.py') != ''", manual)


if __name__ == "__main__":
    unittest.main()
