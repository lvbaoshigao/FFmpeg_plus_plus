#!/usr/bin/env python3
"""Inspect a staged desktop runtime and optionally strip its Linux ELF files."""
from __future__ import annotations

import argparse
from collections import defaultdict
import hashlib
import json
from pathlib import Path
import subprocess


DEVELOPMENT_SUFFIXES = {
    ".pdb", ".ilk", ".exp", ".lib", ".a", ".o", ".obj", ".pch",
    ".idb", ".iobj", ".ipdb",
}
DEVELOPMENT_DIRECTORIES = {"CMakeFiles", ".git", "__pycache__"}


def payload_files(bundle: Path) -> tuple[list[Path], int]:
    """Count real payload files once and reject escaping or dangling symlinks."""
    bundle = bundle.resolve(strict=True)
    if not bundle.is_dir():
        raise ValueError(f"bundle is not a directory: {bundle}")
    files = []
    symlinks = 0
    for path in sorted(bundle.rglob("*")):
        if path.is_symlink():
            target = path.resolve(strict=True)
            if not target.is_relative_to(bundle):
                raise ValueError(f"bundle symlink escapes the installation: {path.relative_to(bundle)}")
            symlinks += 1
        elif path.is_file():
            files.append(path)
    return files, symlinks


def category(path: str) -> str:
    parts = Path(path).parts
    name = Path(path).name.lower()
    if "licenses" in parts or "license" in parts:
        return "licenses"
    if "sources" in parts:
        return "corresponding_sources"
    if "plugins" in parts or "PlugIns" in parts:
        return "qt_plugins"
    if name.startswith(("ffmpegpp", "libffmpegpp")):
        return "application"
    if name.startswith(("ffmpeg.", "ffprobe.", "avcodec", "avdevice", "avfilter", "avformat",
                        "avutil", "swresample", "swscale")):
        return "media_tools"
    if name.startswith(("qt6", "libqt6")) or (name.startswith("qt") and ".framework" in path):
        return "qt_libraries"
    if name.endswith((".so", ".dll", ".dylib")) or ".so." in name:
        return "other_runtime_libraries"
    return "other"


def development_artifacts(bundle: Path, files: list[Path]) -> list[str]:
    found = []
    for path in files:
        relative = path.relative_to(bundle)
        if "licenses" in relative.parts or "sources" in relative.parts:
            continue
        if (path.suffix.lower() in DEVELOPMENT_SUFFIXES
                or any(part in DEVELOPMENT_DIRECTORIES or part.endswith(".dSYM") for part in relative.parts)
                or path.name in {"CMakeCache.txt", "build.ninja", ".ninja_log", ".ninja_deps"}):
            found.append(relative.as_posix())
    return found


def inventory(bundle: Path) -> dict:
    bundle = bundle.resolve(strict=True)
    files, symlinks = payload_files(bundle)
    groups: dict[str, int] = defaultdict(int)
    entries = []
    sizes: dict[int, list[Path]] = defaultdict(list)
    for path in files:
        relative = path.relative_to(bundle).as_posix()
        size = path.stat().st_size
        group = category(relative)
        groups[group] += size
        entries.append({"path": relative, "bytes": size, "category": group})
        if size >= 64 * 1024:
            sizes[size].append(path)
    duplicates = []
    for size, candidates in sizes.items():
        if len(candidates) < 2:
            continue
        hashes: dict[str, list[str]] = defaultdict(list)
        for path in candidates:
            digest = hashlib.sha256()
            with path.open("rb") as source:
                for block in iter(lambda: source.read(1024 * 1024), b""):
                    digest.update(block)
            hashes[digest.hexdigest()].append(path.relative_to(bundle).as_posix())
        for paths in hashes.values():
            if len(paths) > 1:
                duplicates.append({"paths": paths, "bytes_each": size, "duplicate_bytes": size * (len(paths) - 1)})
    return {"total_bytes": sum(groups.values()), "file_count": len(files), "symlink_count": symlinks,
            "categories": dict(sorted(groups.items())),
            "largest_files": sorted(entries, key=lambda item: (-item["bytes"], item["path"]))[:25],
            "duplicate_files": sorted(duplicates, key=lambda item: -item["duplicate_bytes"]),
            "development_artifacts": development_artifacts(bundle, files)}


def prepare_payload(bundle: Path, *, release: bool, strip_tool: str | None = None) -> dict:
    bundle = bundle.resolve(strict=True)
    before = inventory(bundle)
    if release and before["development_artifacts"]:
        raise ValueError("release bundle contains development artifacts: " + ", ".join(before["development_artifacts"]))
    if strip_tool and not release:
        raise ValueError("symbol stripping is only allowed for a release payload")
    stripped = 0
    if strip_tool:
        for path in payload_files(bundle)[0]:
            # Corresponding sources and notices are preserved verbatim.
            relative = path.relative_to(bundle)
            if "sources" in relative.parts or "licenses" in relative.parts:
                continue
            with path.open("rb") as source:
                elf = source.read(4) == b"\x7fELF"
            if elf:
                subprocess.run([strip_tool, "--strip-unneeded", "--", str(path)], check=True)
                stripped += 1
    after = inventory(bundle)
    after.update({"before_strip_bytes": before["total_bytes"],
                  "stripped_bytes": before["total_bytes"] - after["total_bytes"],
                  "elf_files_processed": stripped})
    return after


def append_summary(path: Path, report: dict) -> None:
    lines = ["### Desktop installation size", "", "| Component | MiB |", "| --- | ---: |"]
    for name, size in report["categories"].items():
        lines.append(f"| {name.replace('_', ' ')} | {size / 1024 / 1024:.2f} |")
    lines += [f"| Total | {report['total_bytes'] / 1024 / 1024:.2f} |", "",
              f"Removed {report['stripped_bytes'] / 1024 / 1024:.2f} MiB of symbols from staged copies.", "",
              "| Largest installed files | MiB |", "| --- | ---: |"]
    for item in report["largest_files"][:10]:
        name = item["path"].replace("|", "\\|").replace("`", "\\`")
        lines.append(f"| `{name}` | {item['bytes'] / 1024 / 1024:.2f} |")
    lines.append("")
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("a", encoding="utf-8") as output:
        output.write("\n".join(lines) + "\n")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bundle", type=Path, required=True)
    parser.add_argument("--report", type=Path, required=True)
    parser.add_argument("--summary", type=Path, help="Append a Markdown size summary outside the payload")
    parser.add_argument("--release", action="store_true")
    parser.add_argument("--strip-tool", help="Linux ELF strip tool, applied only to staged copies")
    args = parser.parse_args()
    if args.report.resolve().is_relative_to(args.bundle.resolve()):
        parser.error("write the size report outside the installation payload")
    if args.summary and args.summary.resolve().is_relative_to(args.bundle.resolve()):
        parser.error("write the size summary outside the installation payload")
    report = prepare_payload(args.bundle, release=args.release, strip_tool=args.strip_tool)
    args.report.parent.mkdir(parents=True, exist_ok=True)
    args.report.write_text(json.dumps(report, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    if args.summary:
        append_summary(args.summary, report)
    print(f"Desktop payload {report['total_bytes'] / 1024 / 1024:.2f} MiB, "
          f"{report['file_count']} files, {report['stripped_bytes'] / 1024 / 1024:.2f} MiB symbols removed")
    for name, size in report["categories"].items():
        print(f"  {name} {size / 1024 / 1024:.2f} MiB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
