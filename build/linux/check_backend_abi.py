#!/usr/bin/env python3
"""Verify a bundled Linux backend against its Ubuntu runtime ABI baseline."""

from __future__ import annotations

import argparse
import ctypes
import json
import re
import subprocess
import sys
import time
from pathlib import Path

ABI_BASELINES = {
    "22.04": ((2, 35), (3, 4, 30)),
    "24.04": ((2, 39), (3, 4, 33)),
}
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


def check_version_output(
    readelf_output: str, *, baseline: str = "22.04"
) -> dict[str, tuple[str, tuple[int, ...]]]:
    """Return the newest required GLIBC and GLIBCXX versions or raise."""
    if baseline not in ABI_BASELINES:
        raise ValueError(f"unsupported Ubuntu ABI baseline: {baseline}")
    max_glibc, max_glibcxx = ABI_BASELINES[baseline]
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

    for family, maximum in (("GLIBC", max_glibc), ("GLIBCXX", max_glibcxx)):
        required = found.get(family)
        if required is not None and required[1] > maximum:
            maximum_version = ".".join(str(part) for part in maximum)
            raise ValueError(
                f"backend requires {required[0]}; Ubuntu {baseline} supports "
                f"at most {family}_{maximum_version}"
            )
    return found


def check_stack_output(readelf_output: str) -> None:
    """Reject ELF objects that request an executable process stack."""
    for line in readelf_output.splitlines():
        if line.strip().startswith("GNU_STACK") and re.search(r"\bRWE\b", line):
            raise ValueError("backend requests an executable GNU_STACK")


def check_library(
    path: Path, *, load: bool, baseline: str = "22.04"
) -> dict[str, tuple[str, tuple[int, ...]]]:
    if not path.is_file():
        raise FileNotFoundError(f"backend library does not exist: {path}")
    output = subprocess.check_output(
        ["readelf", "--version-info", "--wide", str(path)],
        text=True,
        stderr=subprocess.STDOUT,
    )
    versions = check_version_output(output, baseline=baseline)
    stack_output = subprocess.check_output(
        ["readelf", "--program-headers", "--wide", str(path)],
        text=True,
        stderr=subprocess.STDOUT,
    )
    check_stack_output(stack_output)
    if load:
        library = ctypes.CDLL(str(path))
        for symbol in REQUIRED_SYMBOLS:
            getattr(library, symbol)
    return versions


def _poll_messages(library: ctypes.CDLL) -> list[dict]:
    messages: list[dict] = []
    while True:
        pointer = library.ffmpegpp_poll()
        if not pointer:
            return messages
        try:
            messages.append(json.loads(ctypes.string_at(pointer).decode("utf-8")))
        finally:
            library.ffmpegpp_free(pointer)


def smoke_library(path: Path) -> None:
    """Exercise the real FFI init/ready/ping chain, not just symbol lookup."""
    library = ctypes.CDLL(str(path))
    library.ffmpegpp_init.restype = ctypes.c_int
    library.ffmpegpp_request.argtypes = [ctypes.c_char_p]
    library.ffmpegpp_request.restype = ctypes.c_int
    library.ffmpegpp_poll.restype = ctypes.c_void_p
    library.ffmpegpp_free.argtypes = [ctypes.c_void_p]
    library.ffmpegpp_shutdown.restype = None

    if library.ffmpegpp_init() != 0:
        raise RuntimeError("ffmpegpp_init returned a failure code")
    try:
        deadline = time.monotonic() + 5.0
        ready = False
        while time.monotonic() < deadline and not ready:
            ready = any(message.get("type") == "ready" for message in _poll_messages(library))
            if not ready:
                time.sleep(0.005)
        if not ready:
            raise RuntimeError("backend did not publish a ready message")

        request = b'{"id":"linux-abi-smoke","action":"ping"}'
        if library.ffmpegpp_request(request) != 0:
            raise RuntimeError("ffmpegpp_request(ping) returned a failure code")
        deadline = time.monotonic() + 5.0
        while time.monotonic() < deadline:
            for message in _poll_messages(library):
                if message.get("id") == "linux-abi-smoke":
                    if not message.get("success") or message.get("data", {}).get("pong") is not True:
                        raise RuntimeError(f"backend ping response was not successful: {message}")
                    return
            time.sleep(0.005)
        raise RuntimeError("backend did not reply to ping")
    finally:
        library.ffmpegpp_shutdown()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--baseline", choices=tuple(ABI_BASELINES), default="22.04",
                        help="Ubuntu runtime ABI baseline (default: 22.04)")
    parser.add_argument("--load", action="store_true", help="also dlopen and verify exported FFI symbols")
    parser.add_argument("--smoke", action="store_true", help="exercise init, ready, request and poll through FFI")
    parser.add_argument("library", type=Path, help="bundled libffmpegpp.so")
    args = parser.parse_args()
    try:
        versions = check_library(args.library, load=args.load or args.smoke, baseline=args.baseline)
        if args.smoke:
            smoke_library(args.library)
    except (OSError, ValueError, AttributeError, RuntimeError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"Linux backend compatibility check failed: {error}", file=sys.stderr)
        return 1
    glibc = versions.get("GLIBC", ("GLIBC (no versioned imports)", ()))[0]
    glibcxx = versions.get("GLIBCXX", ("GLIBCXX (no versioned imports)", ()))[0]
    print(f"Linux backend ABI OK for Ubuntu {args.baseline}: {glibc}, {glibcxx}")
    if args.load or args.smoke:
        print(f"Linux backend dlopen OK: {args.library}")
    if args.smoke:
        print("Linux backend FFI smoke OK: init/ready/ping")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
