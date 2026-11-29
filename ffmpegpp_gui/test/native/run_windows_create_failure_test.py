#!/usr/bin/env python3
"""Run repository Windows C++ source through minimal Win32/Flutter SDK stubs."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--verify-baseline", action="store_true",
        help="also verify the two original failure paths in temporary source copies",
    )
    options = parser.parse_args()
    native = Path(__file__).resolve().parent
    windows = native.parents[1] / "third_party/desktop_multi_window/windows"
    headers = [
        "windows.h", "Windows.h", "dwmapi.h", "flutter_windows.h", "tchar.h",
        "rpc.h", "flutter_plugin_registrar.h", "flutter/encodable_value.h",
        "flutter/method_channel.h", "flutter/method_result.h",
        "flutter/plugin_registrar_windows.h", "flutter/standard_method_codec.h",
        "flutter/flutter_view_controller.h",
    ]
    cases = ["controller_failure", "os_window_failure", "plugin_error", "success"]

    with tempfile.TemporaryDirectory(prefix="ffmpegpp-windows-create-") as temporary:
        root = Path(temporary)
        sdk = root / "sdk"
        for name in headers:
            header = sdk / name
            header.parent.mkdir(parents=True, exist_ok=True)
            header.write_text(
                f'#include "{native / "windows_create_failure_stubs.h"}"\n',
                encoding="utf-8",
            )

        def run_sources(label, source, expected_failures):
            executable = root / label
            compiled = subprocess.run([
                os.environ.get("CXX", "c++"), "-std=c++17",
                "-Wall", "-Wextra", "-Wno-unknown-pragmas",
                "-Wno-unused-parameter", "-I", str(sdk), "-I", str(source),
                str(native / "windows_create_failure_test.cpp"), "-o", str(executable),
            ], check=False)
            print(f"{label}: compile exit {compiled.returncode}", flush=True)
            if compiled.returncode:
                return False
            passed = True
            for case in cases:
                result = subprocess.run([str(executable), case], check=False)
                print(f"{label}: {case} exit {result.returncode}", flush=True)
                expected = 1 if case in expected_failures else 0
                passed = passed and result.returncode == expected
            return passed

        passed = run_sources("fixed", windows, set())
        if options.verify_baseline:
            baseline = root / "baseline_sources"
            shutil.copytree(windows, baseline)
            reversions = {
                "win32_window.cpp": (
                    "  if (!OnCreate()) {\n"
                    "    // Release the HWND while the derived window still handles its messages.\n"
                    "    Destroy();\n"
                    "    return false;\n"
                    "  }\n"
                    "  return true;",
                    "  return OnCreate();",
                ),
                "desktop_multi_window_plugin.cpp": (
                    "    if (window_id.empty()) {\n"
                    '      result->Error("window_create_failed", "Failed to create detached window");\n'
                    "      return;\n"
                    "    }\n",
                    "",
                ),
            }
            for name, (new, old) in reversions.items():
                path = baseline / name
                source = path.read_text(encoding="utf-8")
                if source.count(new) != 1:
                    raise RuntimeError(f"Cannot revert known fix in temporary {name}")
                path.write_text(source.replace(new, old), encoding="utf-8")
            passed = run_sources(
                "baseline", baseline, {"controller_failure", "plugin_error"}
            ) and passed
        return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
