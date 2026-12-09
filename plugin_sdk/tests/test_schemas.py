"""Optional Draft 2020-12 validation: install jsonschema in a temporary environment."""
import copy
import importlib.util
import json
from pathlib import Path
import unittest

SDK = Path(__file__).resolve().parents[1]
HAS_JSONSCHEMA = importlib.util.find_spec("jsonschema") is not None


@unittest.skipUnless(HAS_JSONSCHEMA, "install jsonschema to validate full JSON Schemas")
class SchemaTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        from jsonschema import Draft202012Validator
        from referencing import Registry, Resource
        resources = []
        cls.schemas = {}
        for path in (SDK / "schema").glob("*.schema.json"):
            schema = json.loads(path.read_text(encoding="utf-8"))
            schema["$id"] = path.as_uri()
            Draft202012Validator.check_schema(schema)
            cls.schemas[path.name] = schema
            resources.append((path.as_uri(), Resource.from_contents(schema)))
        registry = Registry().with_resources(resources)
        cls.validators = {name: Draft202012Validator(schema, registry=registry)
                          for name, schema in cls.schemas.items()}

    def test_all_examples_and_relative_refs(self):
        validator = self.validators["manifest.schema.json"]
        for path in sorted((SDK / "examples").glob("*/manifest.json")):
            with self.subTest(example=path.parent.name):
                validator.validate(json.loads(path.read_text(encoding="utf-8")))

    def test_new_contribution_capabilities_and_bounds(self):
        validator = self.validators["manifest.schema.json"]
        for name in ("language-ja", "icon-pack", "agent-skills"):
            manifest = json.loads((SDK / "examples" / name / "manifest.json").read_text(encoding="utf-8"))
            with self.subTest(example=name):
                manifest.pop("required_capabilities")
                self.assertFalse(validator.is_valid(manifest))
        manifest = json.loads((SDK / "examples" / "language-ja" / "manifest.json").read_text(encoding="utf-8"))
        manifest["language_packs"] *= 65
        self.assertFalse(validator.is_valid(manifest))

    def test_pack_envelopes_reject_unknown_fields_and_nul(self):
        for example, field, schema_name in (("language-ja", "language_packs", "language.schema.json"),
                                          ("icon-pack", "icon_packs", "icon-pack.schema.json"),
                                          ("agent-skills", "skill_packs", "agent-skills.schema.json")):
            manifest = json.loads((SDK / "examples" / example / "manifest.json").read_text(encoding="utf-8"))
            pack = manifest[field][0]
            validator = self.validators[schema_name]
            with self.subTest(schema=schema_name):
                self.assertTrue(validator.is_valid(pack))
                self.assertFalse(validator.is_valid({**pack, "extra": "x"}))
                self.assertFalse(validator.is_valid({**pack, "name": "\0"}))
                self.assertFalse(validator.is_valid({**pack, "schema_version": 2}))
                self.assertFalse(validator.is_valid({**pack, "schema_version": True}))

    def test_theme_canonical_fields_and_localized_names(self):
        theme = {"kind": "ffmpegpp.theme", "schema_version": 1, "id": "theme", "name": {"ja": "テーマ", "zh-Hant": "主題"},
                 "values": {"theme_preset": "miuix", "card_material": "transparentLiquidGlass", "dark_mode": True,
                            "font_size": 18, "font_family": "Example", "font_weight_index": 4,
                            "use_dynamic_color": False, "disable_animations": True, "nav_auto_hide": True,
                            "mobile_nav_placement": "right", "mobile_bottom_action_side": "left", "mobile_nav_hide_labels": False}}
        validator = self.validators["theme.schema.json"]
        validator.validate(theme)
        for key, value in (("font_size", 25), ("font_weight_index", 0.5), ("font_family", "bad\n"),
                           ("card_material", "html"), ("mobile_nav_placement", "center")):
            with self.subTest(field=key):
                bad = copy.deepcopy(theme)
                bad["values"][key] = value
                self.assertFalse(validator.is_valid(bad))


if __name__ == "__main__":
    unittest.main()
