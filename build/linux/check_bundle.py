#!/usr/bin/env python3
"""Verify the complete Linux bundle, including its FFI backend."""

from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

from check_backend_abi import check_library, smoke_library

EXPECTED_MACHINES = {
    "x64": "Advanced Micro Devices X86-64",
    "arm64": "AArch64",
}
# Match the release/debug build hosts; ARM runners currently use Ubuntu 24.04.
UBUNTU_BASELINES = {"x64": "22.04", "arm64": "24.04"}


def _elf_machine(path: Path) -> str:
    output = subprocess.check_output(["readelf", "-h", str(path)], text=True)
    for line in output.splitlines():
        if line.strip().startswith("Machine:"):
            return line.split(":", 1)[1].strip()
    raise ValueError(f"ELF machine is missing: {path}")


def verify_bundle(bundle: Path, *, arch: str, smoke: bool) -> None:
    if arch not in EXPECTED_MACHINES:
        raise ValueError(f"unsupported bundle architecture: {arch}")
    executable = bundle / "ffmpegpp_gui"
    backend = bundle / "lib" / "libffmpegpp.so"
    launcher = bundle / "ffmpegpp"
    for path in (executable, backend, launcher):
        if not path.is_file():
            raise FileNotFoundError(f"Linux bundle is missing {path}")
    if not executable.stat().st_mode & 0o111:
        raise ValueError(f"bundle executable is not executable: {executable}")
    if not launcher.stat().st_mode & 0o111:
        raise ValueError(f"bundle launcher is not executable: {launcher}")

    machine = _elf_machine(backend)
    if machine != EXPECTED_MACHINES[arch]:
        raise ValueError(f"backend machine is {machine!r}, expected {EXPECTED_MACHINES[arch]!r}")
    dynamic = subprocess.check_output(["readelf", "-d", str(backend)], text=True)
    if re.search(r"Shared library: \[libmpv(?:\.so(?:\.[12])?)?\]", dynamic):
        raise ValueError("core backend links libmpv; mpv must remain an audio-preview-only optional load")

    # ldd catches a missing core system dependency before the .deb is shipped.
    deps = subprocess.run(["ldd", str(backend)], capture_output=True, text=True, check=True)
    missing = [line.strip() for line in deps.stdout.splitlines() if "=> not found" in line]
    if missing:
        raise ValueError(f"backend has unresolved dependencies: {'; '.join(missing)}")

    check_library(backend, load=True, baseline=UBUNTU_BASELINES[arch])
    if smoke:
        smoke_library(backend)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--arch", choices=tuple(EXPECTED_MACHINES), required=True)
    parser.add_argument("--smoke", action="store_true", help="run init/ready/ping through the real FFI")
    args = parser.parse_args()
    try:
        verify_bundle(args.bundle, arch=args.arch, smoke=args.smoke)
    except (OSError, ValueError, AttributeError, RuntimeError, subprocess.CalledProcessError) as error:
        print(f"Linux bundle verification failed: {error}", file=sys.stderr)
        return 1
    print(f"Linux {args.arch} bundle OK (Ubuntu {UBUNTU_BASELINES[args.arch]} ABI): "
          "backend present, loadable, dependencies resolved")
    if args.smoke:
        print("Linux bundle FFI smoke OK: init/ready/ping")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

