#!/usr/bin/env python3
"""Verify that a bundled Linux backend is loadable on Ubuntu 22.04."""

from __future__ import annotations

import argparse
import ctypes
import re
import subprocess
import sys
from pathlib import Path

MAX_GLIBC = (2, 35)
MAX_GLIBCXX = (3, 4, 30)
VERSION_PATTERN = re.compile(r"\bName:\s+(GLIBC(?:XX)?_[0-9]+(?:\.[0-9]+)+)\b")
REQUIRED_SYMBOLS = (
    "ffmpegpp_init",
    "ffmpegpp_request",
    "ffmpegpp_poll",
    "ffmpegpp_free",
    "ffmpegpp_shutdown",
)


def _version_tuple(value: str) -> tuple[int, ...]:
    return tuple(int(part) for part in value.rsplit("_", 1)[1].split("."))


def check_version_output(readelf_output: str) -> dict[str, tuple[str, tuple[int, ...]]]:
    """Return the newest required GLIBC and GLIBCXX versions or raise."""
    marker = "Version needs section"
    if marker not in readelf_output:
        raise ValueError("ELF has no dynamic version-needs section")
    needs = readelf_output.split(marker, 1)[1]
    found: dict[str, tuple[str, tuple[int, ...]]] = {}
    for version in VERSION_PATTERN.findall(needs):
        family = "GLIBCXX" if version.startswith("GLIBCXX_") else "GLIBC"
        parsed = _version_tuple(version)
        if family not in found or parsed > found[family][1]:
            found[family] = (version, parsed)

    for family, maximum in (("GLIBC", MAX_GLIBC), ("GLIBCXX", MAX_GLIBCXX)):
        required = found.get(family)
        if required is not None and required[1] > maximum:
            baseline = ".".join(str(part) for part in maximum)
            raise ValueError(
                f"backend requires {required[0]}; Ubuntu 22.04 supports "
                f"at most {family}_{baseline}"
            )
    return found


def check_library(path: Path, *, load: bool) -> dict[str, tuple[str, tuple[int, ...]]]:
    if not path.is_file():
        raise FileNotFoundError(f"backend library does not exist: {path}")
    output = subprocess.check_output(
        ["readelf", "--version-info", "--wide", str(path)],
        text=True,
        stderr=subprocess.STDOUT,
    )
    versions = check_version_output(output)
    if load:
        library = ctypes.CDLL(str(path))
        for symbol in REQUIRED_SYMBOLS:
            getattr(library, symbol)
    return versions


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--load", action="store_true", help="also dlopen and verify exported FFI symbols")
    parser.add_argument("library", type=Path, help="bundled libffmpegpp.so")
    args = parser.parse_args()
    try:
        versions = check_library(args.library, load=args.load)
    except (OSError, ValueError, AttributeError, subprocess.CalledProcessError) as error:
        print(f"Linux backend compatibility check failed: {error}", file=sys.stderr)
        return 1
    glibc = versions.get("GLIBC", ("GLIBC (no versioned imports)", ()))[0]
    glibcxx = versions.get("GLIBCXX", ("GLIBCXX (no versioned imports)", ()))[0]
    print(f"Linux backend ABI OK for Ubuntu 22.04: {glibc}, {glibcxx}")
    if args.load:
        print(f"Linux backend dlopen OK: {args.library}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
