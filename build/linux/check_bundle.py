#!/usr/bin/env python3
"""Verify a root-CMake Qt installation, its platform plugins and real C ABI."""
from __future__ import annotations
import argparse
import ctypes
import os
import subprocess
import sys
from pathlib import Path
from check_backend_abi import check_library, smoke_library, check_stack_output, REQUIRED_SYMBOLS

EXPECTED_MACHINES = {"x64": "Advanced Micro Devices X86-64", "arm64": "AArch64"}
UBUNTU_BASELINES = {"x64": "22.04", "arm64": "24.04"}


def _elf_machine(path: Path) -> str:
    output = subprocess.check_output(["readelf", "-h", str(path)], text=True)
    for line in output.splitlines():
        if line.strip().startswith("Machine:"):
            return line.split(":", 1)[1].strip()
    raise ValueError(f"ELF machine is missing: {path}")


def verify_bundle(bundle: Path, *, arch: str, smoke: bool, baseline: str | None = None) -> None:
    if arch not in EXPECTED_MACHINES:
        raise ValueError(f"unsupported bundle architecture: {arch}")
    bundle = bundle.resolve()
    executable = bundle / "bin/ffmpegpp_qt"
    backend = bundle / "lib/ffmpegpp/libffmpegpp.so"
    platforms = bundle / "lib/ffmpegpp/qt/plugins/platforms"
    tls = bundle / "lib/ffmpegpp/qt/plugins/tls/libqopensslbackend.so"
    required = (tls, executable, backend, bundle / "bin/qt.conf", platforms / "libqoffscreen.so", platforms / "libqxcb.so")
    for path in required:
        if not path.is_file():
            raise FileNotFoundError(f"Qt installation is missing {path}")
    if not os.access(executable, os.X_OK):
        raise ValueError(f"Qt executable is not executable: {executable}")
    env = os.environ.copy()
    for key in ("FFMPEGPP_LIB", "QT_PLUGIN_PATH", "QT_QPA_PLATFORM_PLUGIN_PATH"):
        env.pop(key, None)
    env["LD_LIBRARY_PATH"] = str(bundle / "lib/ffmpegpp")
    env["QT_QPA_PLATFORM"] = "offscreen"
    for path in (executable, backend, *sorted(platforms.glob("*.so")), tls):
        if _elf_machine(path) != EXPECTED_MACHINES[arch]:
            raise ValueError(f"wrong ELF architecture: {path}")
        deps = subprocess.run(["ldd", str(path)], env=env, capture_output=True, text=True, check=True)
        missing = [line.strip() for line in deps.stdout.splitlines() if "=> not found" in line]
        if missing:
            raise ValueError(f"unresolved dependencies in {path}: {'; '.join(missing)}")
    baseline = baseline or UBUNTU_BASELINES[arch]
    if baseline == "host":
        # A local host check makes no promise about an older Ubuntu ABI.
        check_stack_output(subprocess.check_output(["readelf", "--program-headers", "--wide", str(backend)], text=True))
        library = ctypes.CDLL(str(backend))
        for symbol in REQUIRED_SYMBOLS:
            getattr(library, symbol)
    else:
        check_library(backend, load=True, baseline=baseline)
    if smoke:
        smoke_library(backend)
        for option in ("--network-check", "--backend-check", "--smoke-exit"):
            result = subprocess.run([str(executable), option], env=env, capture_output=True, text=True, timeout=15)
            if result.returncode:
                raise RuntimeError(f"Qt {option} failed: {result.stdout} {result.stderr}")
        print("Qt executable and C ABI init/ready/ping smoke passed")
    print(f"Linux {arch} Qt installation OK; ABI boundary: {baseline}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--arch", choices=tuple(EXPECTED_MACHINES), required=True)
    parser.add_argument("--baseline", choices=("22.04", "24.04", "host"), help="Default is the architecture's Ubuntu baseline; host makes no portability claim")
    parser.add_argument("--smoke", action="store_true")
    args = parser.parse_args()
    try:
        verify_bundle(args.bundle, arch=args.arch, smoke=args.smoke, baseline=args.baseline)
    except (OSError, ValueError, AttributeError, RuntimeError, subprocess.SubprocessError) as error:
        print(f"Qt installation verification failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
