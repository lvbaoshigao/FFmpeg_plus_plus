#!/usr/bin/env python3
"""Set SDK locations and APK versions from the Flutter project's pubspec."""
import argparse
from pathlib import Path
import re


def read_version(pubspec: Path) -> tuple[str, str]:
    # Keep this helper dependency-free: only the top-level version scalar is needed.
    version = re.search(
        r"""^version:[ \t]*(['"]?)([0-9]+\.[0-9]+\.[0-9]+(?:-[0-9A-Za-z.-]+)?)(?:\+([0-9]+))?\1[ \t]*(?:#.*)?$""",
        pubspec.read_text(encoding='utf-8'),
        re.MULTILINE,
    )
    if version is None:
        raise ValueError(f'{pubspec}: expected version: major.minor.patch[-prerelease][+build]')
    # Flutter defaults to build number 1 when the optional +build suffix is absent.
    version_code = int(version.group(3) or '1')
    if not 1 <= version_code <= 2100000000:
        raise ValueError(f'{pubspec}: Android versionCode must be between 1 and 2100000000')
    return version.group(2), str(version_code)


def configure(android_dir: Path, flutter_sdk: Path, android_sdk: Path) -> None:
    if not (flutter_sdk / 'packages/flutter_tools/gradle').is_dir():
        raise ValueError(f'Flutter Gradle plugin is missing from {flutter_sdk}')
    if not android_sdk.is_dir():
        raise ValueError(f'Android SDK directory does not exist: {android_sdk}')
    version_name, version_code = read_version(android_dir.parent / 'pubspec.yaml')
    target = android_dir / 'local.properties'
    original = target.read_text() if target.exists() else ''
    managed_keys = {'sdk.dir', 'flutter.sdk', 'flutter.versionName', 'flutter.versionCode'}
    retained = [line for line in original.splitlines()
                if line.split('=', 1)[0].strip() not in managed_keys]
    def escape(value: Path) -> str:
        return str(value.resolve()).replace(chr(92), chr(92) * 2)
    retained.extend([
        f'sdk.dir={escape(android_sdk)}',
        f'flutter.sdk={escape(flutter_sdk)}',
        f'flutter.versionName={version_name}',
        f'flutter.versionCode={version_code}',
    ])
    target.write_text(chr(10).join(retained) + chr(10))
    print(f'APK version: versionName={version_name}, versionCode={version_code}')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--android-dir', type=Path, required=True)
    parser.add_argument('--flutter-sdk', type=Path, required=True)
    parser.add_argument('--android-sdk', type=Path, required=True)
    args = parser.parse_args()
    configure(args.android_dir, args.flutter_sdk, args.android_sdk)
