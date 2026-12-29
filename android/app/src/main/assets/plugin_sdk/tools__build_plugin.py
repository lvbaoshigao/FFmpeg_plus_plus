#!/usr/bin/env python3
"""Build validated WASM or data-only plugins as deterministic .fppplugin ZIPs.

Python 3.9+ standard library only; no shell invocation or automatic downloads.
The runtime/manager remain authoritative for ABI, permission and schema checks.
"""
import argparse
import json
import os
import re
from pathlib import Path, PurePosixPath
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

SDK_ROOT = Path(__file__).resolve().parents[1]


def compact(value):
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), allow_nan=False)


def normalize_locale(value):
    """Match the host normalizePluginLocale (including script/region casing)."""
    if (not isinstance(value, str) or len(value) > 63 or
            not re.fullmatch(r"[A-Za-z]{2,8}(?:[-_][A-Za-z0-9]{1,8})*", value)):
        raise ValueError("invalid locale tag")
    parts = value.replace("_", "-").split("-")
    return "-".join([parts[0].lower()] + [
        part.title() if len(part) == 4 and part.isalpha() else
        part.upper() if len(part) == 2 and part.isalpha() else part.lower()
        for part in parts[1:]])


def _text(value, label, max_chars=None, max_bytes=None, allow_empty=False, controls=False):
    if not isinstance(value, str) or "\0" in value or (not allow_empty and not value.strip()):
        raise ValueError(label + " must contain valid text")
    if controls and any(ord(char) < 32 or ord(char) == 127 for char in value):
        raise ValueError(label + " must not contain control characters")
    if max_chars is not None and len(value.encode("utf-16-le")) // 2 > max_chars:
        raise ValueError(label + " is too long")
    if max_bytes is not None and len(value.encode("utf-8")) > max_bytes:
        raise ValueError(label + " exceeds its UTF-8 byte budget")
    return value


def _envelope(value, kind, fields):
    if (not isinstance(value, dict) or set(value) - set(fields) or value.get("kind") != kind or
            type(value.get("schema_version")) is not int or value["schema_version"] != 1):
        raise ValueError("invalid " + kind + " envelope")


def _localized_name(value, label):
    if isinstance(value, str):
        return _text(value, label, max_chars=120, controls=True)
    if not isinstance(value, dict) or not 1 <= len(value) <= 32:
        raise ValueError(label + " must be text or a map of 1..32 locales")
    result = {}
    for locale, text in value.items():
        normalized = normalize_locale(locale)
        if normalized in result:
            raise ValueError(label + " contains duplicate locale tags")
        result[normalized] = _text(text, label, max_chars=120, controls=True)
    return result


def validate_language_pack(pack):
    _envelope(pack, "ffmpegpp.language", ("kind", "schema_version", "locale", "name", "fallback", "direction", "strings"))
    pack["locale"] = normalize_locale(pack.get("locale"))
    _text(pack.get("name"), "language name", max_chars=120)
    if pack.get("fallback", "en") not in ("en", "zh") or pack.get("direction", "ltr") not in ("ltr", "rtl"):
        raise ValueError("invalid language fallback or direction")
    strings = pack.get("strings")
    if not isinstance(strings, dict) or not 1 <= len(strings) <= 4096:
        raise ValueError("language strings must contain 1..4096 entries")
    for key, text in strings.items():
        if not isinstance(key, str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]{0,127}", key):
            raise ValueError("invalid language strings key")
        _text(text, "language strings." + key, max_chars=8192, allow_empty=True)
    if len(compact(strings).encode("utf-8")) > 192 * 1024:
        raise ValueError("language strings exceed 192 KiB UTF-8 JSON")


def validate_icon_pack(pack):
    _envelope(pack, "ffmpegpp.icon-pack", ("kind", "schema_version", "id", "name", "icons"))
    identity = pack.get("id")
    if not isinstance(identity, str) or len(identity) > 64 or not re.fullmatch(r"[a-z][a-z0-9_-]*", identity):
        raise ValueError("invalid icon pack id")
    pack["name"] = _localized_name(pack.get("name"), "icon pack name")
    icons = pack.get("icons")
    if not isinstance(icons, dict) or not 1 <= len(icons) <= 128:
        raise ValueError("icon pack must contain 1..128 icons")
    for key, path in icons.items():
        if not isinstance(key, str) or len(key) > 64 or not re.fullmatch(r"[a-z0-9]+(?:-[a-z0-9]+)*", key):
            raise ValueError("icon keys must be Tabler filenames without .svg")
        _package_path(path, "icon pack asset")
        if PurePosixPath(path).suffix.lower() not in (".png", ".jpg", ".jpeg", ".webp"):
            raise ValueError("icon packs support PNG, JPEG and WebP only")


def validate_skill_pack(pack):
    _envelope(pack, "ffmpegpp.agent-skills", ("kind", "schema_version", "id", "name", "skills"))
    def identifier(value):
        _text(value, "skill id", max_bytes=128)
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9._:-]*", value):
            raise ValueError("invalid skill id")
    identifier(pack.get("id"))
    _text(pack.get("name"), "skill pack name", max_bytes=256)
    skills = pack.get("skills")
    if not isinstance(skills, list) or not 1 <= len(skills) <= 32:
        raise ValueError("skill pack must contain 1..32 skills")
    seen = set()
    total = 0
    for skill in skills:
        if not isinstance(skill, dict) or set(skill) - {"id", "name", "description", "instructions"}:
            raise ValueError("invalid skill fields (enabled is host-owned)")
        identifier(skill.get("id"))
        if skill["id"] in seen:
            raise ValueError("duplicate skill id")
        seen.add(skill["id"])
        _text(skill.get("name"), "skill name", max_bytes=256)
        _text(skill.get("description", ""), "skill description", max_bytes=4096, allow_empty=True)
        _text(skill.get("instructions"), "skill instructions", max_bytes=32 * 1024)
        total += len(skill["instructions"].encode("utf-8"))
    if total > 128 * 1024:
        raise ValueError("skill instructions exceed 128 KiB total")


def validate_contributions(manifest):
    for key in ("themes", "ai_configs", "language_packs", "icon_packs", "skill_packs"):
        values = manifest.get(key, [])
        if not isinstance(values, list) or len(values) > 64 or any(not isinstance(value, dict) for value in values):
            raise ValueError(key + " must contain at most 64 objects")
    if "languages" in manifest:
        locales = manifest["languages"]
        if not isinstance(locales, list) or len(locales) > 32:
            raise ValueError("languages must contain at most 32 locale tags")
        normalized = [normalize_locale(locale) for locale in locales]
        if len(set(normalized)) != len(normalized):
            raise ValueError("duplicate declared language")
        manifest["languages"] = normalized
    for pack in manifest.get("language_packs", []):
        validate_language_pack(pack)
    for pack in manifest.get("icon_packs", []):
        validate_icon_pack(pack)
    for pack in manifest.get("skill_packs", []):
        validate_skill_pack(pack)
    capabilities = manifest.get("required_capabilities", [])
    if (not isinstance(capabilities, list) or len(capabilities) > 32 or
            any(not isinstance(capability, str) or len(capability) > 128 or
                not re.fullmatch(r"[a-z][a-z0-9_]*\.v[1-9][0-9]*", capability) for capability in capabilities) or
            len(set(capabilities)) != len(capabilities)):
        raise ValueError("invalid required_capabilities")
    for key, capability in (("languages", "plugin_languages.v1"), ("language_packs", "language_packs.v1"),
                            ("icon_packs", "icon_packs.v1"), ("skill_packs", "agent_skills.v1")):
        if manifest.get(key) and capability not in capabilities:
            raise ValueError(key + " requires required_capabilities: " + capability)


def validate_localizations(value, field_limits, where):
    """Validate display-only translations; the host remains authoritative."""
    if value is None:
        return
    if not isinstance(value, dict) or len(value) > 32:
        raise ValueError(where + " must be an object with at most 32 locales")
    seen = set()
    for locale, texts in value.items():
        if (not isinstance(locale, str) or len(locale) > 63 or
                not re.fullmatch(r"[A-Za-z]{2,8}(?:[-_][A-Za-z0-9]{1,8})*", locale)):
            raise ValueError(where + " contains an invalid locale tag")
        normalized = locale.replace("_", "-").lower()
        if normalized in seen:
            raise ValueError(where + " contains duplicate locale tags")
        seen.add(normalized)
        if not isinstance(texts, dict) or not texts or set(texts) - set(field_limits):
            raise ValueError(where + " contains unsupported display fields")
        for key, text in texts.items():
            if (not isinstance(text, str) or len(text) > field_limits[key] or
                    "\0" in text or (key not in ("Summary", "fun") and not text.strip())):
                raise ValueError(where + "." + key + " contains invalid display text")


def _package_path(value, label):
    if not isinstance(value, str) or not value or len(value) > 240 or not re.fullmatch(r"[A-Za-z0-9_./-]+", value):
        raise ValueError(label + " must be a portable relative package path")
    for part in value.split("/"):
        if part in ("", ".", "..") or part.endswith(".") or re.match(r"^(con|prn|aux|nul|com[1-9]|lpt[1-9])(?:\.|$)", part, re.I):
            raise ValueError("unsafe " + label + " path")
    return value


def _asset_references(manifest):
    references = []
    icon = manifest["Basic_info"].get("Icon")
    if icon is not None:
        references.append(("Icon", _package_path(icon, "Icon"), "cover"))
    for theme in manifest.get("themes", []):
        if "wallpaper" not in theme:
            continue
        wallpaper = theme["wallpaper"]
        if not isinstance(wallpaper, dict) or set(wallpaper) != {"path"}:
            raise ValueError("theme wallpaper must contain only path")
        path = _package_path(wallpaper["path"], "wallpaper")
        if PurePosixPath(path).suffix.lower() not in (".png", ".jpg", ".jpeg", ".webp"):
            raise ValueError("wallpaper must use PNG, JPEG or WebP")
        references.append(("wallpaper", path, "wallpaper"))
    for pack in manifest.get("icon_packs", []):
        for key, path in pack["icons"].items():
            references.append(("icon " + key, _package_path(path, "icon pack asset"), "glyph"))
    return references


def _validate_package_paths(manifest):
    paths = [("manifest", "manifest.json")]
    if manifest.get("module") is not None:
        module = _package_path(manifest["module"], "module")
        if not module.endswith(".wasm"):
            raise ValueError("module must name a .wasm file")
        paths.append(("module", module))
    paths.extend((label, path) for label, path, _ in _asset_references(manifest))
    seen = {}
    for label, path in paths:
        key = path.casefold()
        if key in seen:
            other_label, other_path = seen[key]
            if path == other_path and label not in ("module", "manifest") and other_label not in ("module", "manifest"):
                continue  # Several contributions may deliberately share one exact asset path.
            raise ValueError(label + " and " + other_label + " package paths conflict")
        seen[key] = (label, path)
        if len(seen) > 256:
            raise ValueError("package exceeds 256 entries")
    for key, (label, _) in seen.items():
        parts = key.split("/")
        for index in range(1, len(parts)):
            parent = "/".join(parts[:index])
            if parent in seen:
                raise ValueError(label + " and " + seen[parent][0] + " package paths conflict")


def read_manifest(path):
    if Path(path).stat().st_size > 256 * 1024:
        raise ValueError("manifest exceeds 256 KiB")
    with Path(path).open(encoding="utf-8") as stream:
        manifest = json.load(stream)
    if not isinstance(manifest, dict):
        raise ValueError("manifest must be an object")
    for key in ("format_version", "api_version"):
        if type(manifest.get(key)) is not int or manifest[key] != 1:
            raise ValueError(key + " must be integer 1")
    basic = manifest.get("Basic_info")
    required_basic = {"Name", "Version", "IsPreview", "Summary"}
    allowed_basic = required_basic | {"Author", "Icon", "localizations"}
    if not isinstance(basic, dict) or not required_basic <= set(basic) or set(basic) - allowed_basic:
        raise ValueError("Basic_info requires Name, Version, IsPreview and Summary; optional fields are Author, Icon and localizations")
    if not all(isinstance(basic[k], str) and basic[k] for k in ("Name", "Version", "Summary")) or type(basic["IsPreview"]) is not bool:
        raise ValueError("invalid Basic_info types")
    validate_localizations(basic.get("localizations"), {"Name": 120, "Summary": 4096}, "Basic_info.localizations")
    nodes = manifest.get("Node_info", [])
    if not isinstance(nodes, list):
        raise ValueError("Node_info must be an array")
    for node in nodes:
        if not isinstance(node, dict):
            raise ValueError("node declaration must be an object")
        validate_localizations(node.get("localizations"), {"name": 120, "fun": 4096}, "node.localizations")
        fields = node.get("fields", [])
        if not isinstance(fields, list):
            raise ValueError("node.fields must be an array")
        for field in fields:
            if not isinstance(field, dict):
                raise ValueError("field declaration must be an object")
            validate_localizations(field.get("localizations"), {"label": 256}, "field.localizations")
    author = basic.get("Author")
    if author is not None and (not isinstance(author, str) or not author.strip() or len(author) > 120):
        raise ValueError("Author must be a non-empty string of at most 120 characters")
    icon = basic.get("Icon")
    if icon is not None:
        _package_path(icon, "Icon")
        if PurePosixPath(icon).suffix.lower() not in (".png", ".jpg", ".jpeg", ".webp", ".gif"):
            raise ValueError("Icon must use PNG, JPEG, WebP or GIF")
    if not isinstance(manifest.get("id"), str) or not isinstance(manifest.get("app_version"), str):
        raise ValueError("id and app_version must be strings")
    module = manifest.get("module")
    adaptive_examples = {"org.ffmpegpp.examples." + name
                         for name in ("loudness-normalize", "silence-trim", "auto-crop")}
    if manifest["id"] in adaptive_examples:
        if "media_analysis.v1" not in manifest.get("required_capabilities", []):
            raise ValueError("adaptive examples require required_capabilities: media_analysis.v1")
        if manifest["app_version"] != ">=6.0.0-beta3 <7.0.0":
            raise ValueError("adaptive examples require app_version >=6.0.0-beta3 <7.0.0")
    validate_contributions(manifest)
    _validate_package_paths(manifest)
    if "settings" in manifest:
        settings = manifest["settings"]
        if "settings.v1" not in manifest.get("required_capabilities", []):
            raise ValueError("settings.v1 capability is required")
        if (not isinstance(settings, dict) or set(settings) - {"name", "schema_version", "fields"} or
                type(settings.get("schema_version")) is not int or settings["schema_version"] != 1 or
                not isinstance(settings.get("fields"), list) or len(settings["fields"]) > 64):
            raise ValueError("invalid settings declaration")
        if "name" in settings:
            _text(settings["name"], "settings.name", max_chars=120, controls=True)
        for field in settings["fields"]:
            if not isinstance(field, dict):
                raise ValueError("invalid settings field")
            validate_localizations(field.get("localizations"), {"label": 256}, "settings field.localizations")
    platforms = manifest.get("platforms")
    if "platforms" in manifest and (not isinstance(platforms, list) or not platforms or
            not all(p in ("windows", "linux", "macos", "android") for p in platforms) or
            len(set(platforms)) != len(platforms)):
        raise ValueError("invalid platforms")
    for node in nodes:
        action = node.get("host_action")
        if not module and not action:
            raise ValueError("nodes require a WASM module or host_action")
        if "host_action" in node and (module or action not in ("video.crop", "video.flip")):
            raise ValueError("invalid host_action")
        if "editor" in node and node["editor"] != "visual_crop":
            raise ValueError("invalid node editor")
        if action or "editor" in node:
            if "host_nodes.v1" not in manifest.get("required_capabilities", []):
                raise ValueError("host_nodes.v1 capability is required")
            if node.get("input_types") != ["video"] or node.get("output_type") != "video":
                raise ValueError("host nodes require video input and output")
            fields = {f["key"]: f for f in node.get("fields", []) if isinstance(f.get("key"), str)}
            if len(fields) != len(node.get("fields", [])):
                raise ValueError("missing or duplicate host node field")
            if action == "video.flip":
                axis = fields.get("axis", {})
                if ("editor" in node or set(fields) != {"axis"} or axis.get("type") != "select" or
                        axis.get("options") not in (["horizontal", "vertical"], ["vertical", "horizontal"]) or
                        axis.get("default") not in axis["options"]):
                    raise ValueError("invalid flip fields")
            else:
                keys = {"crop_x", "crop_y", "crop_w", "crop_h"}
                if (action and set(fields) != keys) or any(
                        fields.get(k, {}).get("type") != "integer" or type(fields[k].get("default")) is not int or
                        fields[k]["default"] < (1 if k in ("crop_w", "crop_h") else 0) for k in keys):
                    raise ValueError("invalid crop fields")
    # Reject NaN/Infinity and enforce the same compact UTF-8 JSON budget as the host.
    if len(compact(manifest).encode("utf-8")) > 256 * 1024:
        raise ValueError("manifest exceeds 256 KiB")
    return manifest


def find_compiler(explicit=None):
    if explicit:
        candidate = shutil.which(explicit) or str(Path(explicit).expanduser())
        if Path(candidate).is_file():
            return candidate
        raise ValueError("clang not found: " + explicit)
    names = []
    if os.environ.get("WASI_SDK_PATH"):
        names.append(str(Path(os.environ["WASI_SDK_PATH"]) / "bin" / ("clang.exe" if os.name == "nt" else "clang")))
    if os.environ.get("EMSDK"):
        names.append(str(Path(os.environ["EMSDK"]) / "upstream" / "bin" / ("clang.exe" if os.name == "nt" else "clang")))
    if os.environ.get("CLANG"):
        names.append(os.environ["CLANG"])
    names.append("clang")
    for name in names:
        candidate = shutil.which(name) or name
        if Path(candidate).is_file():
            return candidate
    raise ValueError("Install LLVM clang+wasm-ld, WASI SDK, or Emscripten; pass --clang or set WASI_SDK_PATH")


def find_linker(compiler, explicit=None):
    if explicit:
        candidate = shutil.which(explicit) or str(Path(explicit).expanduser())
        if Path(candidate).is_file():
            return candidate
        raise ValueError("wasm-ld not found: " + explicit)
    sibling = Path(compiler).resolve().parent / ("wasm-ld.exe" if os.name == "nt" else "wasm-ld")
    if sibling.is_file():
        return str(sibling)
    for name in ("wasm-ld", "wasm-ld-21", "wasm-ld-20", "wasm-ld-19", "wasm-ld-18", "wasm-ld-17"):
        candidate = shutil.which(name)
        if candidate:
            return candidate
    raise ValueError("wasm-ld missing; install the LLVM linker or pass --wasm-ld")


def generated_header(manifest):
    nodes = manifest.get("Node_info", [])
    fields = nodes[0].get("fields", []) if nodes else []
    data = {"FPP_BASIC_JSON": manifest["Basic_info"], "FPP_NODES_JSON": {"nodes": nodes}, "FPP_EDITOR_JSON": {"fields": fields}}
    return "/* Generated from manifest.json. Do not edit. */\n" + "".join(
        "#define " + key + " " + json.dumps(compact(value)) + "\n" for key, value in data.items()
    )


def valid_icon_bytes(path, data):
    if not isinstance(data, bytes) or not data or len(data) > 512 * 1024:
        return False
    suffix = PurePosixPath(path).suffix.lower()
    return {
        ".png": data.startswith(b"\x89PNG\r\n\x1a\n"),
        ".jpg": data.startswith(b"\xff\xd8\xff"),
        ".jpeg": data.startswith(b"\xff\xd8\xff"),
        ".gif": data.startswith((b"GIF87a", b"GIF89a")),
        ".webp": len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP",
    }.get(suffix, False)


def read_icon(example, manifest):
    icon = manifest["Basic_info"].get("Icon")
    if icon is None:
        return None
    root = Path(example).resolve()
    source = Path(example)
    for part in icon.split("/"):
        source = source / part
        if source.is_symlink():
            raise ValueError("icon assets cannot be symlinks")
    resolved = source.resolve()
    if root not in resolved.parents or not resolved.is_file():
        raise ValueError("icon asset must be a regular file inside the example directory")
    size = resolved.stat().st_size
    if size <= 0 or size > 512 * 1024:
        raise ValueError("icon asset is invalid or exceeds 512 KiB")
    data = resolved.read_bytes()
    if not valid_icon_bytes(icon, data):
        raise ValueError("icon asset is invalid or exceeds 512 KiB")
    return data


def image_dimensions(path, data):
    """Bounded container/header checks; the host still fully decodes each image."""
    suffix = PurePosixPath(path).suffix.lower()
    if suffix == ".png" and data.startswith(b"\x89PNG\r\n\x1a\n"):
        import zlib
        position = 8
        dimensions = None
        pixels = False
        ended = False
        while position + 12 <= len(data):
            length = int.from_bytes(data[position:position + 4], "big")
            kind = data[position + 4:position + 8]
            end = position + 12 + length
            if end > len(data):
                raise ValueError("truncated PNG chunk")
            payload = data[position + 8:end - 4]
            if zlib.crc32(kind + payload) != int.from_bytes(data[end - 4:end], "big"):
                raise ValueError("invalid PNG checksum")
            if dimensions is None:
                if kind != b"IHDR" or length != 13:
                    raise ValueError("PNG must start with IHDR")
                dimensions = struct.unpack(">II", payload[:8])
            if kind == b"acTL":
                raise ValueError("animated package images are not supported")
            if kind == b"IDAT":
                pixels = True
            if kind == b"IEND":
                ended = length == 0 and end == len(data)
                break
            position = end
        if dimensions is not None and pixels and ended:
            return dimensions
    elif suffix in (".jpg", ".jpeg") and data.startswith(b"\xff\xd8\xff") and data.endswith(b"\xff\xd9"):
        position = 2
        while position + 4 <= len(data):
            if data[position] != 0xff:
                break
            while position < len(data) and data[position] == 0xff:
                position += 1
            if position >= len(data):
                break
            marker = data[position]
            position += 1
            if marker in (0xd8, 0x01) or 0xd0 <= marker <= 0xd7:
                continue
            length = int.from_bytes(data[position:position + 2], "big")
            if length < 2 or position + length > len(data):
                break
            if marker in (0xc0, 0xc1, 0xc2, 0xc3, 0xc5, 0xc6, 0xc7, 0xc9, 0xca, 0xcb, 0xcd, 0xce, 0xcf) and length >= 8:
                height, width = struct.unpack(">HH", data[position + 3:position + 7])
                return width, height
            if marker == 0xda:
                break
            position += length
    elif suffix == ".webp" and len(data) >= 12 and data[:4] == b"RIFF" and data[8:12] == b"WEBP":
        if int.from_bytes(data[4:8], "little") + 8 != len(data):
            raise ValueError("invalid WebP RIFF length")
        position = 12
        dimensions = None
        pixels = False
        while position + 8 <= len(data):
            kind = data[position:position + 4]
            length = int.from_bytes(data[position + 4:position + 8], "little")
            end = position + 8 + length
            if end > len(data):
                raise ValueError("truncated WebP chunk")
            payload = data[position + 8:end]
            if kind in (b"ANIM", b"ANMF") or (kind == b"VP8X" and payload and payload[0] & 2):
                raise ValueError("animated package images are not supported")
            if kind == b"VP8X" and length == 10:
                dimensions = (int.from_bytes(payload[4:7], "little") + 1,
                              int.from_bytes(payload[7:10], "little") + 1)
            elif kind == b"VP8L" and length >= 5 and payload[0] == 0x2f:
                bits = int.from_bytes(payload[1:5], "little")
                dimensions = dimensions or ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1)
                pixels = True
            elif kind == b"VP8 " and length >= 10 and payload[3:6] == b"\x9d\x01\x2a":
                dimensions = dimensions or (int.from_bytes(payload[6:8], "little") & 0x3fff,
                                            int.from_bytes(payload[8:10], "little") & 0x3fff)
                pixels = True
            position = end + (length & 1)
        if dimensions is not None and pixels and position == len(data):
            return dimensions
    raise ValueError("invalid or unsupported image container: " + path)


def _validate_resources(manifest, resources):
    expected = {path for _, path, _ in _asset_references(manifest)}
    if set(resources) != expected:
        raise ValueError("package resources must match declared assets (missing or extra asset)")
    for label, path, kind in _asset_references(manifest):
        data = resources[path]
        maximum = 8 * 1024 * 1024 if kind == "wallpaper" else 512 * 1024
        if not isinstance(data, bytes) or not data or len(data) > maximum:
            raise ValueError(label + " asset is empty or exceeds its byte budget")
        if kind == "cover":
            if not valid_icon_bytes(path, data):
                raise ValueError("invalid plugin cover icon")
            continue
        width, height = image_dimensions(path, data)
        if width <= 0 or height <= 0 or (kind == "glyph" and (width > 1024 or height > 1024)):
            raise ValueError(label + " dimensions must be 1..1024 pixels")
        if kind == "wallpaper" and width * height > 32 * 1024 * 1024:
            raise ValueError("wallpaper exceeds 32 megapixels")
    for pack in manifest.get("icon_packs", []):
        if sum(len(resources[path]) for path in pack["icons"].values()) > 4 * 1024 * 1024:
            raise ValueError("icon pack exceeds 4 MiB (counted per icon entry)")


def read_resources(example, manifest):
    resources = {}
    for label, path, kind in _asset_references(manifest):
        if path in resources:
            continue
        source = _relative_file(example, path, label)
        maximum = 8 * 1024 * 1024 if kind == "wallpaper" else 512 * 1024
        if source.stat().st_size <= 0 or source.stat().st_size > maximum:
            raise ValueError(label + " asset is empty or exceeds its byte budget")
        resources[path] = source.read_bytes()
    _validate_resources(manifest, resources)
    return resources


def package_bytes(manifest, wasm=None, icon_bytes=None, resources=None):
    import io
    validate_contributions(manifest)
    _validate_package_paths(manifest)
    output = io.BytesIO()
    entries = {"manifest.json": (compact(manifest) + "\n").encode("utf-8")}
    if manifest.get("module"):
        if wasm is None or not wasm.startswith(b"\0asm\x01\0\0\0"):
            raise ValueError("compiled module is missing or is not WebAssembly version 1")
        entries[manifest["module"]] = wasm
    icon = manifest["Basic_info"].get("Icon")
    assets = dict(resources or {})
    if icon_bytes is not None:
        if icon is None or (icon in assets and assets[icon] != icon_bytes):
            raise ValueError("icon bytes supplied without a matching manifest icon path")
        assets[icon] = icon_bytes
    _validate_resources(manifest, assets)
    entries.update(assets)
    if len(entries["manifest.json"]) > 256 * 1024:
        raise ValueError("manifest exceeds 256 KiB")
    if len(entries) > 256 or sum(len(data) for data in entries.values()) > 32 * 1024 * 1024:
        raise ValueError("package exceeds 256 entries or 32 MiB expanded data")
    if any(len(data) > 8 * 1024 * 1024 for data in entries.values()):
        raise ValueError("package file exceeds 8 MiB")
    with zipfile.ZipFile(output, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as archive:
        for name in sorted(entries):
            info = zipfile.ZipInfo(name, date_time=(2026, 1, 1, 0, 0, 0))
            info.compress_type = zipfile.ZIP_DEFLATED
            info.create_system = 3
            info.external_attr = 0o100644 << 16
            archive.writestr(info, entries[name])
    data = output.getvalue()
    if len(data) > 16 * 1024 * 1024:
        raise ValueError("compressed package exceeds 16 MiB")
    return data


def _relative_file(example, value, label):
    if not isinstance(value, str) or not value or "\\" in value or ":" in value:
        raise ValueError(label + " must be a relative POSIX path")
    parts = value.split("/")
    if any(part in ("", ".", "..") for part in parts) or PurePosixPath(value).is_absolute():
        raise ValueError("unsafe " + label + " path")
    root = Path(example).resolve()
    candidate = root
    for part in parts:
        candidate = candidate / part
        if candidate.is_symlink():
            raise ValueError(label + " paths cannot contain symlinks")
    try:
        resolved = candidate.resolve(strict=True)
    except OSError as error:
        raise ValueError(label + " file does not exist: " + value) from error
    if root not in resolved.parents or not resolved.is_file():
        raise ValueError(label + " must be a regular file inside the example directory")
    return resolved


def resolve_sources(example, sources=None):
    example = Path(example).resolve()
    if sources is not None:
        if isinstance(sources, (str, Path)):
            candidates = [str(sources)]
        elif isinstance(sources, (list, tuple)):
            candidates = list(sources)
        else:
            raise ValueError("sources must be a sequence of relative paths")
    else:
        config = example / "build.json"
        candidates = None
        if config.exists():
            if config.is_symlink() or not config.is_file():
                raise ValueError("build.json must be a regular file")
            if config.stat().st_size > 65536:
                raise ValueError("build.json exceeds 64 KiB")
            with config.open(encoding="utf-8") as stream:
                settings = json.load(stream)
            if not isinstance(settings, dict) or set(settings) - {"sources"}:
                raise ValueError("build.json must be an object containing only sources")
            if "sources" in settings:
                candidates = settings["sources"]
        if candidates is None:
            candidates = ["plugin.c"]
    if not isinstance(candidates, list) or not candidates:
        raise ValueError("at least one source file is required")
    if len(candidates) > 32:
        raise ValueError("at most 32 source files may be compiled")
    result = []
    seen = set()
    for value in candidates:
        source = _relative_file(example, value, "source")
        if source.stat().st_size > 8 * 1024 * 1024:
            raise ValueError("source file exceeds 8 MiB: " + str(value))
        identity = source.relative_to(example).as_posix().casefold()
        if identity in seen:
            raise ValueError("duplicate source file: " + str(value))
        seen.add(identity)
        suffix = source.suffix.lower()
        if source.suffix == ".C" or suffix in (".cc", ".cpp", ".cxx"):
            language = "c++"
        elif suffix == ".c":
            language = "c"
        else:
            raise ValueError("source files must use .c, .cc, .cpp or .cxx: " + str(value))
        result.append((source, language))
    return result


def resolve_test_cases(example, test_cases=None):
    if test_cases is not None:
        path = Path(test_cases).expanduser()
        if not path.is_file():
            raise ValueError("test case file not found: " + str(path))
        return path.resolve()
    automatic = Path(example) / "selftest.json"
    return automatic.resolve() if automatic.is_file() else None


def _paths_alias(left, right):
    if left == right:
        return True
    try:
        return os.path.samefile(left, right)
    except (OSError, ValueError):
        return False


def _validate_outputs(outputs, inputs):
    for index, (name, path) in enumerate(outputs):
        if path.exists() and path.is_dir():
            raise ValueError(name + " destination must be a file")
        for other_name, other_path in outputs[:index]:
            if _paths_alias(path, other_path):
                raise ValueError(name + " and " + other_name + " destinations must be different")
        for input_name, input_path in inputs:
            if _paths_alias(path, input_path):
                raise ValueError(name + " destination must not overwrite " + input_name)


def _atomic_write_files(files):
    staged = []
    try:
        for destination, data in files:
            destination.parent.mkdir(parents=True, exist_ok=True)
            descriptor, name = tempfile.mkstemp(prefix="." + destination.name + ".", suffix=".tmp",
                                                dir=str(destination.parent))
            staged_path = Path(name)
            staged.append((staged_path, destination))
            with os.fdopen(descriptor, "wb") as stream:
                stream.write(data)
                stream.flush()
                os.fsync(stream.fileno())
            os.chmod(staged_path, 0o644)
        for staged_path, destination in staged:
            os.replace(staged_path, destination)
    finally:
        for staged_path, _ in staged:
            try:
                staged_path.unlink()
            except FileNotFoundError:
                pass


def build(example, output, clang=None, wasm_ld=None, emit_wasm=None, self_test=False, fixtures=None,
          sources=None, test_cases=None):
    example = Path(example).expanduser().resolve()
    manifest_path = _relative_file(example, "manifest.json", "manifest")
    manifest = read_manifest(manifest_path)
    resources = read_resources(example, manifest)
    if not manifest.get("module") and (sources is not None or test_cases is not None):
        raise ValueError("data-only packages do not accept source or WASM test-case flags")
    selected_sources = resolve_sources(example, sources) if manifest.get("module") else []
    selected_tests = resolve_test_cases(example, test_cases) if manifest.get("module") else None
    output = Path(output).expanduser().resolve()
    wasm_path = Path(emit_wasm).expanduser().resolve() if emit_wasm is not None else None
    fixtures_path = Path(fixtures).expanduser().resolve() if fixtures is not None else None
    if output.suffix != ".fppplugin":
        raise ValueError("output must use the .fppplugin extension")
    if wasm_path is not None and not manifest.get("module"):
        raise ValueError("data-only plugin has no WASM to emit")
    if fixtures_path is not None and not manifest.get("module"):
        raise ValueError("self-test fixtures require a compiled WASM module")
    inputs = [("manifest", manifest_path)]
    inputs.extend(("source", path) for path, _ in selected_sources)
    if selected_tests is not None:
        inputs.append(("test cases", selected_tests))
    inputs.extend(("asset", (example / path).resolve()) for path in resources)
    config_path = example / "build.json"
    if config_path.exists():
        inputs.append(("build configuration", config_path.resolve()))
    outputs = [("output", output)]
    if wasm_path is not None:
        outputs.append(("WASM", wasm_path))
    if fixtures_path is not None:
        outputs.append(("fixtures", fixtures_path))
    _validate_outputs(outputs, inputs)

    wasm = None
    fixture_data = None
    with tempfile.TemporaryDirectory(prefix="ffmpegpp-plugin-") as temp:
        temporary = Path(temp)
        if manifest.get("module"):
            compiler = find_compiler(clang)
            linker = find_linker(compiler, wasm_ld)
            (temporary / "manifest.generated.h").write_text(generated_header(manifest), encoding="ascii")
            target = temporary / "plugin.wasm"
            common = [compiler, "--target=wasm32", "-O2", "-nostdlib", "-fno-builtin", "-fvisibility=hidden",
                      "-mno-simd128", "-mno-atomics", "-mno-bulk-memory", "-mno-reference-types",
                      "-Werror", "-Wall", "-Wextra", "-I", str(SDK_ROOT / "include"), "-I", str(temporary)]
            objects = []
            for index, (source, language) in enumerate(selected_sources):
                object_file = temporary / ("source-" + str(index) + ".o")
                if language == "c++":
                    language_flags = ["-x", "c++", "-std=c++17", "-fno-exceptions", "-fno-rtti", "-nostdinc++"]
                else:
                    language_flags = ["-x", "c", "-std=c11"]
                command = common + language_flags + ["-c", str(source), "-o", str(object_file)]
                print("Compile:", subprocess.list2cmdline(command), flush=True)
                subprocess.run(command, check=True, timeout=60)
                objects.append(object_file)
            # LLD exports local memory by default, including LLVM 14, which
            # does not accept the newer --export-memory option.
            command = [compiler, "--target=wasm32", "-nostdlib", "-fuse-ld=" + str(linker),
                       "-Wl,--no-entry,--initial-memory=131072,--max-memory=16777216,--strip-all",
                       *map(str, objects), "-o", str(target)]
            print("Link:", subprocess.list2cmdline(command), flush=True)
            subprocess.run(command, check=True, timeout=60)
            if self_test or fixtures_path is not None or selected_tests is not None:
                node = shutil.which("node")
                if not node:
                    raise ValueError("self-testing requires Node.js; compilation itself does not")
                check = [node, str(SDK_ROOT / "tools" / "self_test.mjs"), str(target), str(manifest_path)]
                if selected_tests is not None:
                    check += ["--test-cases", str(selected_tests)]
                if fixtures_path is not None:
                    fixture_stage = temporary / "fixtures.json"
                    check += ["--fixtures", str(fixture_stage)]
                subprocess.run(check, check=True, timeout=30)
                if fixtures_path is not None:
                    fixture_data = fixture_stage.read_bytes()
            wasm = target.read_bytes()
        data = package_bytes(manifest, wasm, resources=resources)
    writes = [(output, data)]
    if wasm_path is not None:
        writes.append((wasm_path, wasm))
    if fixtures_path is not None:
        writes.append((fixtures_path, fixture_data))
    _atomic_write_files(writes)
    print("Package:", output, "(" + str(len(data)) + " bytes)", flush=True)
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--example", type=Path, default=SDK_ROOT / "examples" / "audio-gain")
    parser.add_argument("--output", type=Path, default=SDK_ROOT / "dist" / "audio-gain.fppplugin")
    parser.add_argument("--clang", help="LLVM clang executable (not the emcc wrapper)")
    parser.add_argument("--wasm-ld", help="LLVM WASM linker executable")
    parser.add_argument("--emit-wasm", type=Path, help="also save the compiled .wasm fixture")
    parser.add_argument("--self-test", action="store_true", help="test WASM exports with Node.js; data-only packages validate declarations and assets")
    parser.add_argument("--fixtures", type=Path, help="save self-test requests/responses for native runtime tests")
    parser.add_argument("--source", action="append", dest="sources", help="C/C++ source path relative to --example; repeatable")
    parser.add_argument("--test-cases", type=Path, help="JSON self-test cases; defaults to example/selftest.json when present")
    args = parser.parse_args()
    try:
        build(args.example, args.output, args.clang, args.wasm_ld, args.emit_wasm, args.self_test, args.fixtures,
              args.sources, args.test_cases)
    except (ValueError, OSError, subprocess.SubprocessError) as error:
        print("Build failed:", error, file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
