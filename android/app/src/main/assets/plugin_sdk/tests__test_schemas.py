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
        cls.schema_trees = {}
        roots = [("sdk", "", SDK / "schema")]
        public = SDK.parent / "docs" / "public" / "schemas"
        if public.is_dir():
            roots.append(("public", "plugin-", public))
        for label, prefix, root in roots:
            resources = []
            schemas = {}
            for path in root.glob("*.schema.json"):
                schema = json.loads(path.read_text(encoding="utf-8"))
                schema["$id"] = path.as_uri()
                Draft202012Validator.check_schema(schema)
                schemas[path.name] = schema
                resources.append((path.as_uri(), Resource.from_contents(schema)))
            registry = Registry().with_resources(resources)
            validators = {name: Draft202012Validator(schema, registry=registry)
                          for name, schema in schemas.items()}
            cls.schema_trees[label] = (prefix, validators)
        cls.validators = cls.schema_trees["sdk"][1]

    def test_all_examples_and_relative_refs(self):
        validator = self.validators["manifest.schema.json"]
        for path in sorted((SDK / "examples").glob("*/manifest.json")):
            with self.subTest(example=path.parent.name):
                validator.validate(json.loads(path.read_text(encoding="utf-8")))

    def test_studio_tools_contract(self):
        manifest = json.loads((SDK / "examples/studio-tools/manifest.json").read_text(encoding="utf-8"))
        for prefix, validators in self.schema_trees.values():
            validator = validators[prefix + "manifest.schema.json"]
            validator.validate(manifest)
            for key, value in (("platforms", []), ("platforms", ["linux", "linux"]), ("platforms", ["ios"]),
                               ("module", "plugin.wasm"), ("required_capabilities", ["language_packs.v1", "settings.v1", "plugin_languages.v1"])):
                self.assertFalse(validator.is_valid({**manifest, key: value}))
            for key, value in (("card_radius", 33), ("control_radius", -1), ("page_color", "#00000000"),
                               ("pure_black_background", 1)):
                broken = copy.deepcopy(manifest)
                broken["themes"][0]["values"][key] = value
                self.assertFalse(validator.is_valid(broken))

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
                 "values": {"theme_preset": "liquidGlass", "card_material": "transparentLiquidGlass", "dark_mode": True,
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

    def test_material_theme_in_sdk_and_public_schema(self):
        theme = {"kind": "ffmpegpp.theme", "schema_version": 1, "id": "jade", "name": "Jade",
                 "values": {"theme_preset": "material", "theme_color": "#FF006A61", "theme_color2": None,
                            "use_theme_color": True, "dark_mode": False, "canvas_bg": "white"}}
        for name, (_, validators) in self.schema_trees.items():
            with self.subTest(tree=name):
                validator = validators["theme.schema.json"]
                validator.validate(theme)
                for key, value in (("theme_preset", "unsupported"), ("mobile_theme", "unsupported"), ("theme_color", "#33006A61"), ("stylesheet", "x")):
                    self.assertFalse(validator.is_valid({**theme, "values": {**theme["values"], key: value}}))

    def test_media_analysis_fixture_shapes_and_legacy_io(self):
        response_validator = self.validators["node-execute-response.schema.json"]
        context_validator = self.validators["request.schema.json"]
        positive_count = 0
        for name in ("loudness-normalize", "silence-trim", "auto-crop"):
            suite = json.loads((SDK / "examples" / name / "selftest.json").read_text())
            for case in suite["cases"]:
                for step in case.get("steps", [case]):
                    # Deliberately bad host replies/contexts are negative business tests.
                    if step.get("entry", case.get("entry")) == "Node_execute":
                        response_validator.validate(step["response"])
                    if case["name"].startswith("synthetic"):
                        context_validator.validate(step["request"])
                        positive_count += 1
        self.assertGreaterEqual(positive_count, 18)
        for method, fields in (("file.read", {"path": "cache/value.txt"}),
                               ("file.write", {"path": "cache/value.txt", "content_base64": ""}),
                               ("http.get", {"url": "https://api.example.org/status"})):
            response_validator.validate({"host_request": {"id": "legacy id", "method": method, **fields}, "continuation": None})
        context_validator.validate({"host_response": {"id": "legacy id", "ok": True, "result": {"bytes": 0}}})
        context_validator.validate({"host_response": {"id": "legacy id", "ok": False, "error": "permission denied"}})

    def test_public_media_analysis_relative_references(self):
        if "public" not in self.schema_trees:
            # Exported SDK has its own schema tree, not the documentation site.
            self.assertTrue((SDK / "schema" / "media-analysis.schema.json").is_file())
            return
        validators = self.schema_trees["public"][1]
        context = validators["plugin-request.schema.json"]
        response = validators["plugin-node-execute-response.schema.json"]
        for name in ("loudness-normalize", "silence-trim", "auto-crop"):
            suite = json.loads((SDK / "examples" / name / "selftest.json").read_text())
            manifest = json.loads((SDK / "examples" / name / "manifest.json").read_text())
            validators["plugin-manifest.schema.json"].validate(manifest)
            for case in suite["cases"]:
                for step in case.get("steps", [case]):
                    if step.get("entry", case.get("entry")) == "Node_execute":
                        response.validate(step["response"])
                    if case["name"].startswith("synthetic"):
                        context.validate(step["request"])

    def test_media_analysis_id_boundaries_in_all_offline_branches(self):
        ids = (("one-letter", "a", True), ("uppercase", "Z", True),
               ("digit", "0", True), ("all-characters", "A0a_.:-", True),
               ("max-length", "a" * 128, True),
               ("max-mixed", "9" + "_.:-" * 31 + "Ab9", True),
               ("empty", "", False), ("leading-underscore", "_id", False),
               ("leading-dot", ".id", False), ("leading-colon", ":id", False),
               ("leading-hyphen", "-id", False), ("slash", "bad/id", False),
               ("space", "bad id", False), ("lf", "valid-id\n", False),
               ("cr", "valid-id\r", False), ("crlf", "valid-id\r\n", False),
               ("internal-lf", "valid\nid", False), ("nul", "valid-id\0suffix", False),
               ("non-ascii", "分析", False), ("non-ascii-suffix", "valid-é", False),
               ("too-long", "a" * 129, False), ("max-plus-lf", "a" * 128 + "\n", False))
        for tree, (prefix, validators) in self.schema_trees.items():
            analysis = validators[prefix + "media-analysis.schema.json"]

            def definition(name):
                return analysis.evolve(schema={**analysis.schema, "$ref": "#/$defs/" + name})

            branches = [("requestId", definition("requestId"), None, ())]
            for example, analyzer in (("loudness-normalize", "loudness"),
                                      ("silence-trim", "silence"), ("auto-crop", "crop")):
                suite = json.loads((SDK / "examples" / example / "selftest.json").read_text())
                steps = suite["cases"][0]["steps"]
                request, reply = steps[0]["response"], steps[1]["request"]
                branches.extend([
                    (analyzer + "Request", definition(analyzer + "Request"), request["host_request"], ("id",)),
                    ("request/" + analyzer, definition("request"), request["host_request"], ("id",)),
                    ("envelope/" + analyzer, analysis, request, ("host_request", "id")),
                    ("node-response/" + analyzer, validators[prefix + "node-execute-response.schema.json"],
                     request, ("host_request", "id")),
                    ("hostResponse/" + analyzer, definition("hostResponse"), reply["host_response"], ("id",)),
                    ("request-context/" + analyzer, validators[prefix + "request.schema.json"],
                     reply, ("host_response", "id")),
                ])
            # A generic context error also matches the intentionally compatible
            # legacy branch; the analysis-specific error definition stays strict.
            branches.append(("hostResponse/error", definition("hostResponse"),
                             {"id": "valid-id", "ok": False, "error": "analysis_failed"}, ("id",)))
            for branch, validator, original, id_path in branches:
                for case, ident, expected in ids:
                    with self.subTest(tree=tree, branch=branch, case=case):
                        value = copy.deepcopy(original)
                        if id_path:
                            target = value
                            for key in id_path[:-1]:
                                target = target[key]
                            target[id_path[-1]] = ident
                        else:
                            value = ident
                        self.assertEqual(validator.is_valid(value), expected)

    def test_legacy_io_id_schema_compatibility(self):
        ids = ("", "legacy id", "legacy\n", "legacy\r", "legacy\r\n", "legacy\0id",
               "旧ID", "_id", "bad/id", "a" * 128, "a" * 129)
        methods = (("file.read", {"path": "cache/value.txt"}, {"content_base64": "", "bytes": 0}),
                   ("file.write", {"path": "cache/value.txt", "content_base64": ""}, {"bytes": 0}),
                   ("http.get", {"url": "https://api.example.org/status"},
                    {"status": 200, "content_base64": "", "content_type": "text/plain"}))
        for tree, (prefix, validators) in self.schema_trees.items():
            node = validators[prefix + "node-execute-response.schema.json"]
            context = validators[prefix + "request.schema.json"]
            for method, fields, result in methods:
                for ident in ids:
                    with self.subTest(tree=tree, method=method, id=repr(ident)):
                        request = {"host_request": {"id": ident, "method": method, **fields}, "continuation": None}
                        self.assertEqual(node.is_valid(request), 1 <= len(ident) <= 128)
                        context.validate({"host_response": {"id": ident, "ok": True, "result": result}})
                        # The two error protocols have the same shape, so this
                        # combined context retains arbitrary legacy string IDs.
                        for error in ("permission denied", "analysis_failed"):
                            context.validate({"host_response": {"id": ident, "ok": False, "error": error}})

    def test_media_analysis_rejects_unknown_types_fields_and_mixed_envelopes(self):
        validator = self.validators["node-execute-response.schema.json"]
        path = SDK / "examples" / "loudness-normalize" / "selftest.json"
        original = json.loads(path.read_text())["cases"][0]["steps"][0]["response"]
        for key, value in (("path", "/private/input"), ("timeout", 120000), ("analyzer", "unknown"), ("id", "bad/id")):
            bad = copy.deepcopy(original)
            bad["host_request"][key] = value
            self.assertFalse(validator.is_valid(bad))
        for key, value in (("target_i", True), ("target_tp", "-1.5"), ("target_lra", None), ("dual_mono", 0)):
            bad = copy.deepcopy(original)
            bad["host_request"]["options"][key] = value
            self.assertFalse(validator.is_valid(bad))
        for extra in ({"operation": "media.copy"}, {"error": "x"}, {"output": {"status": "none", "reason": "x"}}):
            self.assertFalse(validator.is_valid({**original, **extra}))
        context = self.validators["request.schema.json"]
        root = json.loads(path.read_text())["cases"][0]["steps"][1]["request"]
        for key, value in (("input_i", "-inf"), ("input_tp", True), ("path", "x")):
            bad = copy.deepcopy(root)
            bad["host_response"]["result"]["data"][key] = value
            self.assertFalse(context.is_valid(bad))
        for changed in (None, {"api_version": 1}, {**root["host"]["media_analysis"], "extra": 1}):
            bad = copy.deepcopy(root)
            bad["host"]["media_analysis"] = changed
            self.assertFalse(context.is_valid(bad))
        for key in ("capabilities", "media_analysis"):
            bad = copy.deepcopy(root)
            del bad["host"][key]
            self.assertFalse(context.is_valid(bad))


if __name__ == "__main__":
    unittest.main()
