import json
import unittest
from pathlib import Path

FIXTURE = Path(__file__).resolve().parent / "fixtures" / "protocol_fixture.json"


class ProtocolFixtureTests(unittest.TestCase):
    def test_fixture_covers_frozen_protocol(self):
        value = json.loads(FIXTURE.read_text(encoding="utf-8"))
        manifest = value["manifest"]
        self.assertEqual(manifest["format_version"], 1)
        self.assertIn("settings.v1", manifest["required_capabilities"])
        node = manifest["Node_info"][0]
        self.assertEqual(node["default_color"], "#2F80ED")
        self.assertEqual(node["output_policy"], "optional")
        self.assertEqual(node["connection_rules"]["upstream"]["deny"][0], {"category": "control"})

        request = value["requests"][0]
        self.assertIn("settings", request)
        self.assertNotIn("settings", request["host"])
        self.assertEqual(request["host"]["capabilities"][-1], "theme_wallpaper.v1")
        context = request["file_context"]
        self.assertEqual(context["schema_version"], 1)
        self.assertEqual(context["phase"], "execute")
        self.assertEqual(context["input"]["extension"], "wav")
        self.assertIsNone(context["input"]["width"])

    def test_optional_none_is_explicit_and_non_path_based(self):
        result = value = json.loads(FIXTURE.read_text(encoding="utf-8"))["expected_optional_none"]
        self.assertEqual(set(result), {"output"})
        self.assertEqual(set(result["output"]), {"status", "reason"})
        self.assertEqual(result["output"]["status"], "none")
        self.assertTrue(result["output"]["reason"].strip())


if __name__ == "__main__":
    unittest.main()
