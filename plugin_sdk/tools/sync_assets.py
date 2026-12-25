#!/usr/bin/env python3
"""Mirror SDK resources, public schemas and separate application notices."""
import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
GUI = ROOT.parent / "ffmpegpp_gui"
ASSETS = GUI / "assets" / "plugin_sdk"
# The SDK exporter reads FILES only. Native dependencies and the renderer
# embedded inside liquid_glass_widgets need their own notices in the app.
ENGINE = GUI / "third_party" / "liquid_glass_widgets" / "lib" / "src" / "engine"
APP_NOTICES = {
    "THIRD_PARTY_NOTICES.md": ROOT.parent / "THIRD_PARTY_NOTICES.md",
    "nlohmann-json.txt": ROOT.parent / "server_cpp/third_party_licenses/nlohmann-json.txt",
    "miniz.txt": ROOT.parent / "server_cpp/third_party_licenses/miniz.txt",
    "LICENSE-WAMR": ROOT.parent / "server_cpp/runtime/LICENSE-WAMR",
    "liquid_glass_widgets_engine/LICENSE": ENGINE / "LICENSE",
    "liquid_glass_widgets_engine/ATTRIBUTION.md": ENGINE / "ATTRIBUTION.md",
}
PUBLIC_SCHEMAS = ROOT.parent / "docs" / "public" / "schemas"
SCHEMAS = {
    "schema/manifest.schema.json": "plugin-manifest.schema.json",
    "schema/request.schema.json": "plugin-request.schema.json",
    "schema/node-execute-response.schema.json": "plugin-node-execute-response.schema.json",
    "schema/media-analysis.schema.json": "plugin-media-analysis.schema.json",
    "schema/theme.schema.json": "theme.schema.json",
    "schema/ai-config.schema.json": "ai-config.schema.json",
    "schema/language.schema.json": "language.schema.json",
    "schema/icon-pack.schema.json": "icon-pack.schema.json",
    "schema/agent-skills.schema.json": "agent-skills.schema.json"
}
FILES = [
    "README.md", "LICENSE", "include/ffmpegpp_plugin.h",
    "include/ffmpegpp_json.h", "include/ffmpegpp_ffmpeg.h",
    "include/ffmpegpp_media_analysis.h", "schema/media-analysis.schema.json",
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
    "tests/test_data_packs.py", "tests/test_schemas.py", "tests/test_media_analysis.py",
    "examples/media-toolkit/README.md", "examples/media-toolkit/manifest.json",
    "examples/media-toolkit/build.json", "examples/media-toolkit/selftest.json",
    "examples/media-toolkit/plugin.cpp", "examples/media-toolkit/filters.c",
    "examples/media-toolkit/filters.h",
    "examples/common/adaptive_media.h",
    "examples/loudness-normalize/README.md", "examples/loudness-normalize/manifest.json",
    "examples/loudness-normalize/plugin.c", "examples/loudness-normalize/selftest.json",
    "examples/silence-trim/README.md", "examples/silence-trim/manifest.json",
    "examples/silence-trim/plugin.c", "examples/silence-trim/selftest.json",
    "examples/auto-crop/README.md", "examples/auto-crop/manifest.json",
    "examples/auto-crop/plugin.c", "examples/auto-crop/selftest.json",
]


def public_schema_bytes(source):
    """Rewrite local references to public filenames, preserving offline lookup."""
    names = {Path(name).name: target for name, target in SCHEMAS.items()}
    def rewrite(value):
        if isinstance(value, dict):
            result = {key: rewrite(item) for key, item in value.items()}
            if "$ref" in result:
                filename, marker, fragment = result["$ref"].partition("#")
                if filename in names:
                    result["$ref"] = names[filename] + (marker + fragment if marker else "")
            return result
        if isinstance(value, list):
            return [rewrite(item) for item in value]
        return value
    return (json.dumps(rewrite(json.loads((ROOT / source).read_text(encoding="utf-8"))),
                       ensure_ascii=False, indent=2) + "\n").encode("utf-8")


def synchronize(check=False):
    if (ROOT / "LICENSE").read_bytes() != (ROOT.parent / "LICENSE").read_bytes():
        raise ValueError("plugin_sdk/LICENSE must match the repository LICENSE")
    expected = {name.replace("/", "__"): (ROOT / name).read_bytes() for name in FILES}
    expected["files.json"] = (json.dumps(FILES, indent=2) + "\n").encode("utf-8")
    if len(expected) != len(FILES) + 1:
        raise ValueError("flat SDK asset names collide")
    # Qt-only checkouts share the SDK and public schemas without a Flutter app.
    # Never recreate a removed frontend just to synchronize generated resources.
    has_flutter = (GUI / "pubspec.yaml").is_file()
    targets = {ASSETS / name: data for name, data in expected.items()} if has_flutter else {}
    if has_flutter:
        targets.update({GUI / "assets/licenses" / name: source.read_bytes()
                        for name, source in APP_NOTICES.items()})
        # Keep both independently stored Tabler subsets with the same MIT text.
        targets[GUI / "rele/logic_gates/LICENSE"] = (GUI / "assets/tabler_icons/LICENSE").read_bytes()
    targets.update({PUBLIC_SCHEMAS / target: public_schema_bytes(source)
                    for source, target in SCHEMAS.items()})
    stale = [path for path, data in targets.items()
             if not path.is_file() or path.read_bytes() != data]
    if check:
        if stale:
            paths = ", ".join(str(path.relative_to(ROOT.parent)) for path in stale)
            print("Outdated assets:", paths, file=sys.stderr)
            return 1
    else:
        for path in stale:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(targets[path])
    print("SDK assets:", len(FILES), "sources; public schemas:", len(SCHEMAS),
          "application notices:", len(APP_NOTICES) + 1 if has_flutter else 0,
          "verified" if check else "synchronized")
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    sys.exit(synchronize(parser.parse_args().check))
