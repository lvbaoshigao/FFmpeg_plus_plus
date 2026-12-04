#!/usr/bin/env python3
"""Create private Android signing inputs from CI environment secrets."""
import argparse
import base64
import os
from pathlib import Path
import sys


def _escape_property(value: str) -> str:
    """Escape a Java Properties value into ASCII without losing characters."""
    escaped = []
    for index, char in enumerate(value):
        codepoint = ord(char)
        if char == "\\":
            escaped.append("\\\\")
        elif char == "\t":
            escaped.append("\\t")
        elif char == "\n":
            escaped.append("\\n")
        elif char == "\r":
            escaped.append("\\r")
        elif char == "\f":
            escaped.append("\\f")
        elif char in "=:#!" or (char == " " and (index == 0 or value[index - 1] == " ")):
            escaped.append("\\" + char)
        elif codepoint < 0x20 or codepoint > 0x7E:
            encoded = char.encode("utf-16-be")
            for offset in range(0, len(encoded), 2):
                escaped.append(f"\\u{int.from_bytes(encoded[offset:offset + 2], 'big'):04x}")
        else:
            escaped.append(char)
    return "".join(escaped)


def write_signing_inputs(output: Path, keystore: Path, env: dict[str, str]) -> None:
    secret_names = {
        "keystore": "FFMPEGPP_ANDROID_KEYSTORE_BASE64",
        "storePassword": "FFMPEGPP_ANDROID_KEYSTORE_PASSWORD",
        "keyAlias": "FFMPEGPP_ANDROID_KEY_ALIAS",
        "keyPassword": "FFMPEGPP_ANDROID_KEY_PASSWORD",
    }
    values = {key: env.get(name, "") for key, name in secret_names.items()}
    missing = [name for key, name in secret_names.items() if not values[key]]
    if missing:
        raise ValueError("missing required Android signing environment values: " + ", ".join(missing))

    try:
        encoded = "".join(values["keystore"].split()).encode("ascii")
        keystore_bytes = base64.b64decode(encoded, validate=True)
    except (UnicodeEncodeError, ValueError) as error:
        raise ValueError("Android keystore secret is not valid base64") from error
    if not keystore_bytes:
        raise ValueError("decoded Android keystore is empty")

    keystore.parent.mkdir(parents=True, exist_ok=True)
    output.parent.mkdir(parents=True, exist_ok=True)
    keystore.write_bytes(keystore_bytes)
    keystore.chmod(0o600)
    props = {
        "keyAlias": values["keyAlias"],
        "keyPassword": values["keyPassword"],
        "storeFile": str(keystore.resolve()),
        "storePassword": values["storePassword"],
    }
    content = "".join(f"{key}={_escape_property(value)}\n" for key, value in props.items())
    output.write_text(content, encoding="ascii")
    output.chmod(0o600)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True, help="ignored key.properties destination")
    parser.add_argument("--keystore", type=Path, required=True, help="temporary keystore destination")
    args = parser.parse_args()
    try:
        write_signing_inputs(args.output, args.keystore, dict(os.environ))
    except (OSError, ValueError) as error:
        print(f"ERROR: cannot prepare Android signing inputs: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
