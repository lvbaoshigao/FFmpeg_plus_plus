#!/usr/bin/env python3
"""Mirror reviewed SDK text resources to one flat Flutter asset directory."""
import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT.parent / "ffmpegpp_gui" / "assets" / "plugin_sdk"
PUBLIC_SCHEMAS = ROOT.parent / "docs" / "public" / "schemas"
SCHEMAS = {
    "schema/manifest.schema.json": "plugin-manifest.schema.json",
    "schema/request.schema.json": "plugin-request.schema.json",
    "schema/node-execute-response.schema.json": "plugin-node-execute-response.schema.json",
    "schema/theme.schema.json": "theme.schema.json",
    "schema/ai-config.schema.json": "ai-config.schema.json",
    "schema/language.schema.json": "language.schema.json",
    "schema/icon-pack.schema.json": "icon-pack.schema.json",
    "schema/agent-skills.schema.json": "agent-skills.schema.json"
}
FILES = [
    "README.md", "LICENSE", "include/ffmpegpp_plugin.h",
    "include/ffmpegpp_json.h", "include/ffmpegpp_ffmpeg.h",
    "schema/manifest.schema.json", "schema/request.schema.json",
    "schema/node-execute-response.schema.json",
    "schema/theme.schema.json", "schema/ai-config.schema.json",
    "schema/language.schema.json", "schema/icon-pack.schema.json",
    "schema/agent-skills.schema.json", "reference/language-strings.json",
    "tools/build_plugin.py", "tools/self_test.mjs",
    "examples/audio-gain/manifest.json", "examples/audio-gain/plugin.c",
    "examples/video-flip/manifest.json", "examples/video-flip/plugin.c",
    "examples/theme-ai/manifest.json",
    "examples/language-ja/manifest.json", "examples/language-zh-hant/manifest.json",
    "examples/agent-skills/manifest.json", "examples/icon-pack/manifest.json",
    "examples/icon-pack/make_icons.py",
    "tests/test_data_packs.py", "tests/test_schemas.py",
    "examples/media-toolkit/README.md", "examples/media-toolkit/manifest.json",
    "examples/media-toolkit/build.json", "examples/media-toolkit/selftest.json",
    "examples/media-toolkit/plugin.cpp", "examples/media-toolkit/filters.c",
    "examples/media-toolkit/filters.h",
]


def synchronize(check=False):
    expected = {name.replace("/", "__"): (ROOT / name).read_bytes() for name in FILES}
    expected["files.json"] = (json.dumps(FILES, indent=2) + "\n").encode("utf-8")
    if len(expected) != len(FILES) + 1:
        raise ValueError("flat SDK asset names collide")
    targets = {ASSETS / name: data for name, data in expected.items()}
    targets.update({PUBLIC_SCHEMAS / target: (ROOT / source).read_bytes()
                    for source, target in SCHEMAS.items()})
    stale = [str(path.relative_to(ROOT.parent)) for path, data in targets.items()
             if not path.is_file() or path.read_bytes() != data]
    if check:
        if stale:
            print("Outdated SDK assets:", ", ".join(stale), file=sys.stderr)
            return 1
    else:
        for path, data in targets.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
    print("SDK assets:", len(FILES), "sources; public schemas:", len(SCHEMAS),
          "verified" if check else "synchronized")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    sys.exit(synchronize(parser.parse_args().check))
