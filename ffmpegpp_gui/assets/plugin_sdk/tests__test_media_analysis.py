"""Native C11/C++17 boundary tests for the freestanding analysis helper.

No mocked measurements are claimed as media validation. jsonschema validation
lives in test_schemas.py; these tests compile and execute the actual header.
"""
import copy
import ctypes
import importlib.util
import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

SDK = Path(__file__).resolve().parents[1]
LIMITS = dict(max_wall_time_ms=120000, max_total_wall_time_ms=240000,
              max_requests=3, max_request_bytes=4096, max_response_bytes=16384,
              max_total_response_bytes=49152, max_media_duration_seconds=14400,
              max_crop_samples=12)
CAP = dict(api_version=1, analyzers=["loudness", "silence", "crop"], limits=LIMITS)
LOUDNESS = dict(duration_seconds=8, input_i=-23.45, input_tp=-6.12,
                input_lra=4.2, input_thresh=-33.6, target_offset=0.03)
SILENCE = dict(duration_seconds=7, leading_silence_seconds=1,
               trailing_silence_seconds=1, trim_start_seconds=1, trim_end_seconds=6)
CROP = dict(duration_seconds=4, width=320, height=240, x=32, y=40, w=256,
            h=160, samples_requested=6, samples_valid=6)


def response(analyzer, data=None, status="ok", reason=None):
    return {"host_response": {"id": "test", "ok": True, "result": {
        "api_version": 1, "analyzer": analyzer,
        "stream": {"type": "video" if analyzer == "crop" else "audio", "index": 0},
        "status": status, "reason": reason, "data": data}}}


HARNESS = r'''
#include "ffmpegpp_media_analysis.h"
#ifdef __cplusplus
extern "C" {
#endif
int caps(const char *text, int size) {
    fpp_json_doc doc; fpp_json_value root; fpp_media_analysis_capabilities cap;
    if (fpp_json_parse(&doc, text, size) || fpp_json_root(&doc, &root)) return -1;
    if (fpp_media_analysis_capabilities_init(&root, &cap)) return -1;
    return fpp_media_analysis_supports(&cap, "crop") ? 1 : 0;
}
int result_id(const char *text, int size, const char *analyzer, const char *expected_id) {
    fpp_json_doc doc; fpp_json_value root; fpp_media_analysis_response value;
    if (fpp_json_parse(&doc, text, size) || fpp_json_root(&doc, &root)) return -1;
    if (fpp_media_analysis_response_init(&root, expected_id, analyzer, 0, &value))
        return value.ok == 0 && value.data.type == FPP_JSON_INVALID ? -1 : -99;
    return value.ok;
}
int result(const char *text, int size, const char *analyzer) {
    return result_id(text, size, analyzer, "test");
}
int request(int analyzer, char *out, int cap, double a, double b, double c,
            int flag, const char *id, const char *stage, int index, int *length) {
    if (analyzer == 0) return fpp_media_analyze_loudness(out, cap, id, index, a,b,c,flag,stage,length);
    if (analyzer == 1) return fpp_media_analyze_silence(out, cap, id, index, a,b,stage,length);
    return fpp_media_analyze_crop(out, cap, id, index, a,flag,stage,length);
}
int decimal(char *out, int cap, double value, int *length) {
    return fpp_media_analysis_decimal(out, cap, value, length);
}
int contains(const char *text, int size, const char *wanted, int validate) {
    fpp_json_doc doc = {text, size, 0, size, FPP_JSON_MAX_DEPTH};
    fpp_json_value root;
    if ((validate && fpp_json_parse(&doc, text, size)) || fpp_json_root(&doc, &root)) return 0;
    return fpp_host_array_contains(&root, wanted);
}
#ifdef __cplusplus
}
#endif
'''


class AdaptiveBuildContractTest(unittest.TestCase):
    def test_examples_must_declare_analysis_requirement(self):
        spec = importlib.util.spec_from_file_location("adaptive_builder", SDK / "tools" / "build_plugin.py")
        builder = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(builder)
        for name in ("loudness-normalize", "silence-trim", "auto-crop"):
            original = builder.read_manifest(SDK / "examples" / name / "manifest.json")
            for field, value in (("required_capabilities", []), ("app_version", ">=6.0.0-beta2 <7.0.0")):
                invalid = {**original, field: value}
                with self.subTest(example=name, field=field), tempfile.TemporaryDirectory() as directory:
                    manifest = Path(directory) / "manifest.json"
                    manifest.write_text(json.dumps(invalid))
                    with self.assertRaises(ValueError):
                        builder.read_manifest(manifest)


class MediaHelperTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory(prefix="fpp-media-helper-")
        cls.libs = []
        source = Path(cls.temp.name) / "helper.c"
        source.write_text(HARNESS, encoding="utf-8")
        for compiler, language, standard in (("cc", "c", "c11"), ("c++", "c++", "c++17")):
            executable = shutil.which(compiler)
            if not executable:
                raise RuntimeError(compiler + " is required for helper verification")
            output = source.with_name(language.replace("+", "p") + ".so")
            subprocess.run([executable, "-x", language, "-std=" + standard, "-shared", "-fPIC",
                            "-Wall", "-Wextra", "-Werror", "-I", str(SDK / "include"),
                            str(source), "-o", str(output)], check=True, capture_output=True, text=True)
            lib = ctypes.CDLL(str(output))
            lib.caps.argtypes = [ctypes.c_char_p, ctypes.c_int]
            lib.result.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p]
            lib.result_id.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p]
            lib.request.argtypes = [ctypes.c_int, ctypes.c_void_p, ctypes.c_int,
                                    ctypes.c_double, ctypes.c_double, ctypes.c_double,
                                    ctypes.c_int, ctypes.c_char_p, ctypes.c_char_p,
                                    ctypes.c_int, ctypes.POINTER(ctypes.c_int)]
            lib.decimal.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.c_double, ctypes.POINTER(ctypes.c_int)]
            lib.contains.argtypes = [ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_int]
            cls.libs.append(lib)

    @classmethod
    def tearDownClass(cls):
        cls.libs.clear()
        cls.temp.cleanup()

    def check(self, method, value, expected, *extra):
        encoded = value.encode() if isinstance(value, str) else json.dumps(value, allow_nan=False).encode()
        for lib in self.libs:
            self.assertEqual(getattr(lib, method)(encoded, len(encoded), *extra), expected)

    def test_full_capability_membership_and_invalid_tails(self):
        items = ["feature-" + str(i) for i in range(256)]
        for lib in self.libs:
            encoded = json.dumps(items).encode()
            for position in (0, 128, 255):
                self.assertEqual(lib.contains(encoded, len(encoded), items[position].encode(), 1), 1)
            self.assertEqual(lib.contains(encoded, len(encoded), b"missing", 1), 0)
            # The new linear scan must still reject a malformed/over-limit tail
            # after finding the requested first element, including raw views.
            for raw in (b'["feature-0",]', b'["feature-0",bad]', b'["feature-0"',
                        json.dumps(items + ["over-limit"]).encode()):
                self.assertEqual(lib.contains(raw, len(raw), b"feature-0", 0), 0)

    def test_complete_host_fixture_keeps_capabilities_and_context(self):
        for name in ("loudness-normalize", "silence-trim", "auto-crop"):
            example = SDK / "examples" / name
            manifest = json.loads((example / "manifest.json").read_text())
            self.assertEqual(manifest["limits"]["fuel"], 8000000)
            self.assertLessEqual(manifest["limits"]["fuel"], 10000000)
            cases = json.loads((example / "selftest.json").read_text())["cases"]
            case = next(c for c in cases if c["name"] == "synthetic-complete-host-context-two-fresh-instances")
            self.assertEqual(len(case["steps"]), 2)
            for step in case["steps"]:
                request = step["request"]
                self.assertGreater(len(request["host"]["ffmpeg"]["filters"]), 40)
                self.assertGreater(len(request["host"]["ffmpeg"]["options"]), 20)
                self.assertEqual(request["host"]["locale"], "zh-Hant-TW")
                self.assertTrue(request["settings"])
                self.assertEqual(request["file_context"]["input"]["provenance"], "current")
            self.assertIn("host_response", case["steps"][1]["request"])

    def test_capability_strict_limits_and_list(self):
        host = {"host": {"api_version": 1, "capabilities": ["media_analysis.v1"], "media_analysis": CAP}}
        self.check("caps", host, 1)
        for field, changed in (("api_version", True), ("api_version", 1.5), ("extra", 1),
                               ("analyzers", ["crop", "crop"]), ("analyzers", ["unknown"]), ("limits", {})):
            bad = copy.deepcopy(host)
            bad["host"]["media_analysis"][field] = changed
            self.check("caps", bad, -1)
        for field, value in LIMITS.items():
            for changed in (0, value + 1, True, str(value), None):
                bad = copy.deepcopy(host)
                bad["host"]["media_analysis"]["limits"][field] = changed
                self.check("caps", bad, -1)
        bad = copy.deepcopy(host)
        bad["host"]["media_analysis"]["limits"]["max_total_wall_time_ms"] = 1
        self.check("caps", bad, -1)
        bad = copy.deepcopy(host)
        for features in ([], ["media_analysis.v1", "media_analysis.v1"], ["media_analysis.v1", True], ["media_analysis.v1", "bad\n"]):
            bad["host"]["capabilities"] = features
            self.check("caps", bad, -1)

    def test_response_success_and_dynamic_geometry(self):
        for analyzer, data in (("loudness", LOUDNESS), ("silence", SILENCE), ("crop", CROP)):
            self.check("result", response(analyzer, data), 1, analyzer.encode())
            for key in data:
                bad = copy.deepcopy(data)
                bad[key] = True
                self.check("result", response(analyzer, bad), -1, analyzer.encode())
            bad = {**data, "path": "/private/input"}
            self.check("result", response(analyzer, bad), -1, analyzer.encode())
        for changed in ({"x": 33}, {"w": 320}, {"w": 2}, {"samples_valid": 2}, {"samples_valid": 7}):
            self.check("result", response("crop", {**CROP, **changed}), -1, b"crop")
        self.check("result", response("silence", {**SILENCE, "trailing_silence_seconds": 2}), -1, b"silence")
        self.check("result", response("silence", {**SILENCE, "trim_end_seconds": 1}), -1, b"silence")

    def test_no_result_and_all_silent_are_distinct(self):
        for reason in ("non_finite_measurement", "measurement_out_of_range"):
            self.check("result", response("loudness", None, "no_result", reason), 1, b"loudness")
        for reason in ("no_black_borders", "insufficient_samples", "unsafe_crop"):
            self.check("result", response("crop", None, "no_result", reason), 1, b"crop")
        self.check("result", response("crop", CROP, "no_result", "unsafe_crop"), -1, b"crop")
        self.check("result", response("loudness", LOUDNESS, "ok", "unexpected"), -1, b"loudness")
        self.check("result", response("silence", None, "no_result", "no_black_borders"), -1, b"silence")
        silent = dict(duration_seconds=4, leading_silence_seconds=4, trailing_silence_seconds=4,
                      trim_start_seconds=None, trim_end_seconds=None)
        self.check("result", response("silence", silent, "all_silent"), 1, b"silence")
        self.check("result", response("silence", {**silent, "leading_silence_seconds": 3}, "all_silent"), -1, b"silence")

    def test_reply_identity_strict_envelope_and_nonfinite(self):
        original = response("loudness", LOUDNESS)
        for target, field, changed in (("host_response", "id", "wrong"), ("host_response", "extra", 1),
                                      ("result", "analyzer", "crop"), ("result", "api_version", True)):
            bad = copy.deepcopy(original)
            value = bad["host_response"] if target == "host_response" else bad["host_response"]["result"]
            value[field] = changed
            self.check("result", bad, -1, b"loudness")
        raw = json.dumps(original).replace('-23.45', '1e999')
        self.check("result", raw, -1, b"loudness")
        raw = json.dumps(original).replace('"input_i": -23.45', '"input_i": -23.45, "input_i": -20')
        self.check("result", raw, -1, b"loudness")
        huge = json.dumps(original).replace('-23.45', '-23.45' + '0' * 17000)
        self.check("result", huge, -1, b"loudness")
        for token in ('"NaN"', 'null', 'true'):
            self.check("result", json.dumps(original).replace('-23.45', token), -1, b"loudness")

    def test_recoverable_failure_never_supplies_measurements(self):
        failure = {"host_response": {"id": "test", "ok": False, "error": "analysis_stream_missing"}}
        self.check("result", failure, 0, b"loudness")
        for error in ("analysis_timeout", "host_budget", "invalid_response", "/secret/log"):
            self.check("result", {"host_response": {**failure["host_response"], "error": error}}, -1, b"loudness")
        self.check("result", {"host_response": {**failure["host_response"], "result": {}}}, -1, b"loudness")

    def test_writers_min_max_invalid_and_overflow(self):
        cases = [(0, (-70, -9, 1, 0)), (0, (-5, 0, 50, 1)),
                 (1, (-80, .05, 0, 0)), (1, (-20, 2, 0, 0)),
                 (2, (0, 0, 0, 3)), (2, (.25, 0, 0, 12))]
        for lib in self.libs:
            for analyzer, args in cases:
                buffer = ctypes.create_string_buffer(2048)
                length = ctypes.c_int(-1)
                self.assertEqual(lib.request(analyzer, buffer, 2048, *args, b"test", b"after", 15, ctypes.byref(length)), 0)
                decoded = json.loads(buffer.raw[:length.value])
                self.assertEqual(set(decoded), {"host_request", "continuation"})
                self.assertEqual(decoded["host_request"]["stream"]["index"], 15)
                self.assertEqual(decoded["continuation"], {"stage": "after"})
                for cap in (1, 10, length.value - 1):
                    buffer.raw = b"!" * 2048
                    short = ctypes.c_int(999)
                    self.assertLess(lib.request(analyzer, buffer, cap, *args, b"test", b"after", 15, ctypes.byref(short)), 0)
                    self.assertEqual(short.value, 0)
                    self.assertEqual(buffer.raw[cap:], b"!" * (2048 - cap))
            for args in ((-71,-1,7,0), (-16,.01,7,0), (-16,-1,51,0), (-16,-1,7,2), (float('nan'),-1,7,0)):
                length = ctypes.c_int(999)
                self.assertLess(lib.request(0, buffer, 2048, *args, b"test", b"after", 0, ctypes.byref(length)), 0)
                self.assertEqual(length.value, 0)
            for ident, stage, index in ((b"bad/id", b"after", 0), (b"x"*129,b"after",0),
                                        (b"test", b"after\n",0), (b"test", b"x"*65,0), (b"test",b"after",16)):
                self.assertLess(lib.request(0, buffer, 2048, -16,-1,7,0, ident,stage,index,ctypes.byref(length)),0)

    def test_analysis_id_boundaries_in_c11_and_cpp17(self):
        valid_ids = ("a", "Z", "0", "A0a_.:-", "a" * 128, "9" + "_.:-" * 31 + "Ab9")
        invalid_ids = ("", "_id", ".id", ":id", "-id", "bad/id", "bad id",
                       "valid-id\n", "valid-id\r", "valid-id\r\n", "valid\nid",
                       "valid-id\0suffix", "分析", "valid-é", "a" * 129, "a" * 128 + "\n")
        analyzers = (("loudness", LOUDNESS, (-16, -1.5, 7, 0)),
                     ("silence", SILENCE, (-45, .25, 0, 0)),
                     ("crop", CROP, (.1, 0, 0, 6)))
        for language, lib in zip(("c11", "c++17"), self.libs):
            for index, (analyzer, data, args) in enumerate(analyzers):
                for ident in valid_ids + invalid_ids:
                    valid = ident in valid_ids
                    with self.subTest(language=language, analyzer=analyzer, id=repr(ident)):
                        # Writers accept NUL-terminated C strings, so an embedded
                        # NUL is tested as a JSON reply, not passed as a hidden suffix.
                        if "\0" not in ident:
                            buffer = ctypes.create_string_buffer(2048)
                            length = ctypes.c_int(999)
                            code = lib.request(index, buffer, 2048, *args, ident.encode(),
                                               b"after", 0, ctypes.byref(length))
                            self.assertEqual(code, 0 if valid else -7)
                            if valid:
                                self.assertGreater(length.value, 0)
                                self.assertEqual(json.loads(buffer.raw[:length.value])["host_request"]["id"], ident)
                            else:
                                self.assertEqual(length.value, 0)
                        success = response(analyzer, data)
                        success["host_response"]["id"] = ident
                        failure = {"host_response": {"id": ident, "ok": False, "error": "analysis_failed"}}
                        for reply, expected in ((success, 1), (failure, 0)):
                            encoded = json.dumps(reply).encode()
                            code = lib.result_id(encoded, len(encoded), analyzer.encode(), ident.encode())
                            self.assertEqual(code, expected if valid else -1)

    def test_decimal_precision_capacity_and_nonfinite(self):
        for lib in self.libs:
            for value in (-99.123456789, .000000001, .09411764705882353, 14400.0000001, 0):
                buffer = ctypes.create_string_buffer(64)
                length = ctypes.c_int()
                self.assertEqual(lib.decimal(buffer, 64, value, ctypes.byref(length)), 0)
                text = buffer.value.decode()
                self.assertNotIn('e', text)
                self.assertAlmostEqual(float(text), value, delta=0.00000000051)
                self.assertEqual(length.value, len(text))
                self.assertLess(lib.decimal(buffer, 1, value, ctypes.byref(length)), 0)
                self.assertEqual(length.value, 0)
            for value in (float('nan'), float('inf'), float('-inf'), 1000001):
                self.assertLess(lib.decimal(buffer, 64, value, ctypes.byref(length)), 0)


if __name__ == "__main__":
    unittest.main()
