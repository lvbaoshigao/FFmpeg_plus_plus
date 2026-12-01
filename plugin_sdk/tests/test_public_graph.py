"""Public persisted graphs must match the real carrier, not UI catalog IDs."""
import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
PUBLIC = ROOT / "docs" / "public"
SPEC = importlib.util.spec_from_file_location("fppx_tutorial", PUBLIC / "examples" / "fppx_tool.py")
tutorial = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(tutorial)


class PublicGraphTests(unittest.TestCase):
    def setUp(self):
        self.graph = json.loads((PUBLIC / "examples" / "plugin-media-compress.json").read_text())
        self.plugin = self.graph["nodes"][1]

    def test_existing_and_plugin_compression_examples_validate(self):
        paths = sorted((PUBLIC / "examples").glob("*.json"))
        self.assertGreaterEqual(len(paths), 4)
        for path in paths:
            with self.subTest(path=path.name):
                tutorial.read_graph(path)

    def test_persisted_plugin_envelope_matches_real_manifest(self):
        manifest = json.loads((ROOT / "plugin_sdk/examples/media-toolkit/manifest.json").read_text())
        self.assertEqual(self.plugin["type"], "plugin")
        envelope = self.plugin["params"]["_plugin"]
        self.assertEqual(envelope["id"], manifest["id"])
        self.assertEqual(envelope["version"], manifest["Basic_info"]["Version"])
        source = next(node for node in manifest["Node_info"] if node["id"] == envelope["node"])
        for key in ("id", "name", "fun", "IO", "input_types", "output_type", "schema_version", "fields", "default_color"):
            self.assertEqual(envelope["snapshot"][key], source[key])

    def test_ui_catalog_descriptor_is_rejected_as_persisted_type(self):
        self.plugin["type"] = "plugin:org.ffmpegpp.examples.media-toolkit/video_tone"
        with self.assertRaisesRegex(ValueError, "type"):
            tutorial.validate(self.graph)

    def test_plugin_requires_identity_values_and_snapshot(self):
        for key in ("id", "node", "version", "schema_version", "snapshot"):
            graph = copy.deepcopy(self.graph)
            del graph["nodes"][1]["params"]["_plugin"][key]
            with self.subTest(key=key), self.assertRaises(ValueError):
                tutorial.validate(graph)
        self.plugin["params"]["values"] = []
        with self.assertRaises(ValueError):
            tutorial.validate(self.graph)

    def test_plugin_rejects_forged_or_malformed_snapshot(self):
        for key, value in (("id", "different"), ("IO", {"inputs": True, "outputs": 1}),
                           ("input_types", []), ("input_types", None), ("input_types", ["audio", "audio"]),
                           ("default_color", "#802F80ED"), ("output_policy", "skip"),
                           ("connection_rules", {"upstream": {"allow": []}}),
                           ("connection_rules", {"downstream": {"deny": [{"builtin_type": "plugin"}]}}),
                           ("connection_rules", {"upstream": {"deny": [{"category": "source", "builtin_type": "start"}]}})):
            graph = copy.deepcopy(self.graph)
            graph["nodes"][1]["params"]["_plugin"]["snapshot"][key] = value
            with self.subTest(key=key, value=value), self.assertRaises(ValueError):
                tutorial.validate(graph)

    def test_legacy_omitted_inputs_and_empty_rules_remain_valid(self):
        snapshot = self.plugin["params"]["_plugin"]["snapshot"]
        del snapshot["input_types"]
        snapshot["connection_rules"] = {}
        tutorial.validate(self.graph)

    def test_media_compress_levels_and_default(self):
        params = self.graph["nodes"][2]["params"]
        for level in ("light", "balanced", "strong"):
            params["level"] = level
            tutorial.validate(self.graph)
        del params["level"]
        tutorial.validate(self.graph)
        params["level"] = "unbounded"
        with self.assertRaises(ValueError):
            tutorial.validate(self.graph)

    def test_media_compress_requires_real_media_type(self):
        for value in (None, "unknown", "VIDEO", 1):
            self.graph["nodes"][2]["params"]["media_type"] = value
            with self.subTest(value=value), self.assertRaises(ValueError):
                tutorial.validate(self.graph)

    def test_plugin_compression_pack_round_trip(self):
        with tempfile.TemporaryDirectory() as temp:
            package, output = Path(temp) / "graph.fppx", Path(temp) / "graph.json"
            tutorial.pack(PUBLIC / "examples/plugin-media-compress.json", package, "Plugin + compression")
            self.assertEqual(tutorial.unpack(package, output), "Plugin + compression")
            self.assertEqual(json.loads(output.read_text()), self.graph)

    def test_schema_type_enum_matches_tutorial_and_native_registry(self):
        schema = json.loads((PUBLIC / "schemas/pipeline-graph.schema.json").read_text())
        types = set(schema["$defs"]["node"]["properties"]["type"]["enum"])
        self.assertEqual(types, tutorial.NODE_TYPES)
        registry = (ROOT / "server_cpp/src/node_registry.cpp").read_text()
        for kind in ("plugin", "mediaCompress"):
            self.assertIn('"' + kind + '"', registry)
        self.assertNotIn("oneOf", schema["$defs"]["node"]["properties"]["type"])
        self.assertEqual(schema["$defs"]["pluginEnvelope"]["required"],
                         ["id", "node", "version", "schema_version", "snapshot"])

    def test_public_sdk_schema_mirrors_and_references_exist(self):
        mappings = {"manifest": "plugin-manifest", "request": "plugin-request",
                    "node-execute-response": "plugin-node-execute-response",
                    "theme": "theme", "ai-config": "ai-config"}
        for source, target in mappings.items():
            self.assertEqual((ROOT / ("plugin_sdk/schema/" + source + ".schema.json")).read_bytes(),
                             (PUBLIC / ("schemas/" + target + ".schema.json")).read_bytes())
        def check_refs(value):
            if isinstance(value, dict):
                if "$ref" in value:
                    filename = value["$ref"].split("#", 1)[0]
                    if filename:
                        self.assertTrue((PUBLIC / "schemas" / filename).is_file(), filename)
                for child in value.values():
                    check_refs(child)
            elif isinstance(value, list):
                for child in value:
                    check_refs(child)
        for path in (PUBLIC / "schemas").glob("*.json"):
            check_refs(json.loads(path.read_text()))


if __name__ == "__main__":
    unittest.main()
