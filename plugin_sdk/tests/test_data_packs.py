"""SDK data-only package boundaries; run with python3 -m unittest discover -s plugin_sdk/tests."""
import importlib.util
import io
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zipfile
import zlib

SDK = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("build_plugin", SDK / "tools" / "build_plugin.py")
builder = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(builder)


def png(width=1, height=1, padding=0, animated=False):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" +
            chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)) +
            (chunk(b"acTL", struct.pack(">II", 1, 0)) if animated else b"") +
            (chunk(b"tEXt", b"note\0" + b"x" * padding) if padding else b"") +
            chunk(b"IDAT", zlib.compress((b"\0" + bytes(width * 4)) * height)) + chunk(b"IEND", b""))


def example(name):
    return json.loads((SDK / "examples" / name / "manifest.json").read_text(encoding="utf-8"))


class DataPackTest(unittest.TestCase):
    def test_host_declarations_are_checked_before_packaging(self):
        changes = (
            lambda m: m.update(platforms=[]),
            lambda m: m.update(platforms=["windows", "windows"]),
            lambda m: m.update(platforms=["ios"]),
            lambda m: m["required_capabilities"].remove("host_nodes.v1"),
            lambda m: m["required_capabilities"].remove("settings.v1"),
            lambda m: m["settings"].update(name=""),
            lambda m: m["Node_info"][0].update(host_action="unknown"),
            lambda m: m["Node_info"][0].update(editor="unknown"),
            lambda m: m["Node_info"][0].update(input_types=["audio"]),
            lambda m: m["Node_info"][0]["fields"].pop(),
            lambda m: m["Node_info"][1]["fields"][0].update(default="diagonal"),
            lambda m: m.update(module="module.wasm"),
        )
        with tempfile.TemporaryDirectory() as directory:
            file = Path(directory) / "manifest.json"
            for i, mutate in enumerate(changes):
                manifest = example("studio-tools")
                mutate(manifest)
                file.write_text(json.dumps(manifest), encoding="utf-8")
                with self.subTest(case=i), self.assertRaises(ValueError):
                    builder.read_manifest(file)

    def test_examples_build_without_a_compiler_or_node(self):
        for name in ("studio-tools", "material-theme", "theme-ai", "language-ja", "language-zh-hant", "agent-skills", "icon-pack"):
            with self.subTest(name=name), tempfile.TemporaryDirectory() as temporary:
                output = Path(temporary) / "example.fppplugin"
                builder.build(SDK / "examples" / name, output, clang="missing-clang", self_test=True)
                with zipfile.ZipFile(output) as archive:
                    self.assertIn("manifest.json", archive.namelist())
                    self.assertFalse(any(path.endswith(".wasm") for path in archive.namelist()))
                    manifest = json.loads(archive.read("manifest.json"))
                    self.assertEqual((manifest["api_version"], manifest["format_version"]), (1, 1))
                    if name == "icon-pack":
                        self.assertEqual(builder.image_dimensions("icons/settings.png", archive.read("icons/settings.png")), (16, 16))

    def test_locale_normalization_and_duplicate_rejection(self):
        manifest = example("language-ja")
        manifest["languages"] = ["ZH_hAnt_tw", "JA"]
        manifest["language_packs"][0]["locale"] = "JA"
        builder.validate_contributions(manifest)
        self.assertEqual(manifest["languages"], ["zh-Hant-TW", "ja"])
        self.assertEqual(manifest["language_packs"][0]["locale"], "ja")
        for locales in (["zh-Hant", "ZH_hant"], ["../en"], ["e"], ["ja"] * 33):
            with self.subTest(locales=locales):
                manifest["languages"] = locales
                with self.assertRaises(ValueError):
                    builder.validate_contributions(manifest)

    def test_new_capability_is_required_but_old_manifest_stays_valid(self):
        builder.validate_contributions(example("theme-ai"))
        for name in ("language-ja", "icon-pack", "agent-skills"):
            manifest = example(name)
            manifest.pop("required_capabilities")
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "required_capabilities"):
                builder.validate_contributions(manifest)

    def test_language_empty_translation_is_valid_and_text_is_bounded(self):
        pack = example("language-ja")["language_packs"][0]
        pack["strings"] = {"navProjects": "", "settingsTitle": "語" * 8192}
        builder.validate_language_pack(pack)
        for strings in ({}, {"bad-key": "text"}, {"validKey": "x\0"}, {"validKey": "x" * 8193},
                        {"key" + str(i): "語" * 8192 for i in range(9)}):
            with self.subTest(keys=list(strings)[:2]), self.assertRaises(ValueError):
                builder.validate_language_pack({**pack, "strings": strings})
        builder.validate_language_pack({**pack, "strings": {"k" + str(i): "" for i in range(4096)}})
        with self.assertRaises(ValueError):
            builder.validate_language_pack({**pack, "strings": {"k" + str(i): "" for i in range(4097)}})

    def test_language_utf8_json_budget(self):
        pack = example("language-ja")["language_packs"][0]
        strings = {"k" + str(i): "x" * 8192 for i in range(23)}
        strings["last"] = "x" * (192 * 1024 - len(builder.compact({**strings, "last": ""}).encode("utf-8")))
        builder.validate_language_pack({**pack, "strings": strings})
        strings["last"] += "x"
        with self.assertRaisesRegex(ValueError, "192 KiB"):
            builder.validate_language_pack({**pack, "strings": strings})

    def test_skills_limits_and_host_owned_enabled(self):
        pack = example("agent-skills")["skill_packs"][0]
        skill = pack["skills"][0]
        builder.validate_skill_pack({**pack, "skills": [{**skill, "instructions": "語" * 10922}]})
        for changed in ({"instructions": "語" * 10923}, {"instructions": ""}, {"instructions": "x\0"},
                        {"enabled": False}, {"id": "../escape"}, {"description": "x" * 4097}):
            with self.subTest(changed=list(changed)), self.assertRaises(ValueError):
                builder.validate_skill_pack({**pack, "skills": [{**skill, **changed}]})
        with self.assertRaisesRegex(ValueError, "duplicate"):
            builder.validate_skill_pack({**pack, "skills": [skill, skill]})
        full = [{**skill, "id": "skill-" + str(i), "instructions": "x" * 32768} for i in range(4)]
        builder.validate_skill_pack({**pack, "skills": full})
        with self.assertRaisesRegex(ValueError, "128 KiB"):
            builder.validate_skill_pack({**pack, "skills": full + [{**skill, "id": "last", "instructions": "x"}]})
        with self.assertRaises(ValueError):
            builder.validate_skill_pack({**pack, "skills": [{**skill, "id": "k" + str(i)} for i in range(33)]})

    def test_icon_localized_names_and_paths(self):
        pack = example("icon-pack")["icon_packs"][0]
        pack["name"] = {"ZH_hAnt_tw": "圖示", "ja": "アイコン"}
        builder.validate_icon_pack(pack)
        self.assertIn("zh-Hant-TW", pack["name"])
        for name in ({"ja": "A", "JA": "B"}, " ", "text\n"):
            with self.subTest(name=name), self.assertRaises(ValueError):
                builder.validate_icon_pack({**pack, "name": name})
        for path in ("../a.png", "/a.png", "a\\b.png", "a//b.png", "C:/a.png", "a/%2e.png",
                     "a.png?x", "a./b.png", "CON.png", "a.svg"):
            with self.subTest(path=path), self.assertRaises(ValueError):
                builder.validate_icon_pack({**pack, "icons": {"settings": path}})
        with self.assertRaises(ValueError):
            builder.validate_icon_pack({**pack, "icons": {"bad_key": "a.png"}})

    def test_missing_symlink_and_case_duplicate_resources(self):
        manifest = example("icon-pack")
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            with self.assertRaises(ValueError):
                builder.read_resources(root, manifest)
            (root / "icons").mkdir()
            target = root / "real.png"
            target.write_bytes(png())
            (root / "icons" / "settings.png").symlink_to(target)
            with self.assertRaisesRegex(ValueError, "symlink"):
                builder.read_resources(root, manifest)
        manifest["icon_packs"][0]["icons"]["folder"] = "icons/Settings.png"
        with self.assertRaisesRegex(ValueError, "conflict"):
            builder.package_bytes(manifest, resources={"icons/settings.png": png(), "icons/Settings.png": png()})

    def test_archive_entry_count_and_file_directory_conflicts(self):
        manifest = example("icon-pack")
        template = manifest["icon_packs"][0]
        manifest["icon_packs"] = [{**template, "id": "pack-" + str(pack),
                                   "icons": {"icon-" + str(index): "icons/item-" + str(pack * 128 + index) + ".png"
                                             for index in range(128 if pack == 0 else 127)}} for pack in range(2)]
        resources = {path: png() for pack in manifest["icon_packs"] for path in pack["icons"].values()}
        data = builder.package_bytes(manifest, resources=resources)
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            self.assertEqual(len(archive.namelist()), 256)
        manifest["icon_packs"][1]["icons"]["one-more"] = "icons/last.png"
        with self.assertRaisesRegex(ValueError, "256 entries"):
            builder.package_bytes(manifest, resources={**resources, "icons/last.png": png()})
        manifest = example("icon-pack")
        manifest["icon_packs"][0]["icons"] = {"settings": "MANIFEST.JSON/settings.png"}
        with self.assertRaisesRegex(ValueError, "conflict"):
            builder.package_bytes(manifest, resources={"MANIFEST.JSON/settings.png": png()})

    def test_size_dimensions_animation_and_corruption(self):
        manifest = example("icon-pack")
        builder.package_bytes(manifest, resources={"icons/settings.png": png(1024, 1)})
        for data in (png(1025, 1), png(1, 1025), png(animated=True), png()[:-1], b"x" * (512 * 1024 + 1)):
            with self.subTest(size=len(data)), self.assertRaises(ValueError):
                builder.package_bytes(manifest, resources={"icons/settings.png": data})
        manifest["icon_packs"][0]["icons"] = {"icon-" + str(i): "shared.png" for i in range(9)}
        with self.assertRaisesRegex(ValueError, "4 MiB"):
            builder.package_bytes(manifest, resources={"shared.png": png(padding=500000)})

    def test_jpeg_and_webp_dimension_headers(self):
        # Container inspection is deliberately narrower than the host's full decoder.
        jpeg = b"\xff\xd8\xff\xc0" + struct.pack(">H B H H B", 8, 8, 10, 20, 0) + b"\xff\xd9"
        self.assertEqual(builder.image_dimensions("a.jpg", jpeg), (20, 10))
        payload = b"\x2f" + ((19 | (9 << 14))).to_bytes(4, "little")
        body = b"WEBPVP8L" + len(payload).to_bytes(4, "little") + payload + b"\0"
        webp = b"RIFF" + len(body).to_bytes(4, "little") + body
        self.assertEqual(builder.image_dimensions("a.webp", webp), (20, 10))
        with self.assertRaises(ValueError):
            builder.image_dimensions("a.webp", webp[:-1])

    def test_wallpaper_shared_asset_and_determinism(self):
        manifest = example("icon-pack")
        manifest["themes"] = [{"kind": "ffmpegpp.theme", "schema_version": 1, "id": "wallpaper", "name": "Wallpaper",
                               "wallpaper": {"path": "icons/settings.png"}, "values": {}}]
        resources = {"icons/settings.png": png()}
        first = builder.package_bytes(manifest, resources=resources)
        self.assertEqual(first, builder.package_bytes(manifest, resources=resources))
        with zipfile.ZipFile(io.BytesIO(first)) as archive:
            self.assertEqual(archive.namelist(), ["icons/settings.png", "manifest.json"])
            self.assertEqual(archive.read("icons/settings.png"), resources["icons/settings.png"])
        with self.assertRaises(ValueError):
            builder.package_bytes(manifest)
        with self.assertRaises(ValueError):
            builder.package_bytes(manifest, resources={**resources, "unused.png": png()})

    def test_reference_matches_current_appstrings(self):
        source = SDK.parent / "ffmpegpp_gui" / "lib" / "theme" / "app_strings.dart"
        if not source.is_file():
            self.skipTest("host sources are not bundled in exported SDKs")
        import re
        keys = set(re.findall(r"\bString\s+get\s+([A-Za-z]\w*)", source.read_text(encoding="utf-8")))
        reference = json.loads((SDK / "reference" / "language-strings.json").read_text(encoding="utf-8"))
        self.assertEqual(set(reference["getters"]), keys)
        self.assertEqual(reference["methods"], {"aiModelCount": ["n"], "aiSearchResultsCount": ["n"],
                                               "aiSearchingHint": ["q"], "aiNoSearchResultsHint": ["q"]})


if __name__ == "__main__":
    unittest.main()
