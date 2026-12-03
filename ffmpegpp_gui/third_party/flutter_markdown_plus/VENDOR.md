# flutter_markdown_plus vendor

Source: [flutter_markdown_plus 1.0.12](https://pub.dev/packages/flutter_markdown_plus/versions/1.0.12),
maintained by [Foresight Mobile](https://github.com/foresightmobile/flutter_markdown_plus).
The pub.dev source archive SHA-256 recorded in the local Pub cache is:

```text
fce641d6c2106cc495de1cd603f97a4f9d615a97a64011928ded380dbdade935
```

This directory retains the six upstream `lib/` Dart files, `LICENSE`, `README.md`,
and the package manifest. Upstream examples, tests, screenshots, and generated
files are omitted. The source version remains 1.0.12; this copy is not published.

Local changes:

- Replace the old `package:flutter/material.dart` and `package:flutter/cupertino.dart`
  imports with `material_ui` and `cupertino_ui`, including both IO and web helpers.
- Declare both UI packages directly and require Dart 3.13 / Flutter 3.47 or newer.
- Add `publish_to: none` and omit screenshot metadata for omitted files.
- Remove obsolete `final` modifiers on image helper parameters for Dart 3.13+.
- Sort migrated imports to retain the application's analyzer conventions.

The application uses the extracted UI packages. Upstream 1.0.12 always computes
a fallback style with its ambient Material/Cupertino theme, even when a caller
provides a style sheet, and builds Material `SelectableText` for selectable text.
Keeping the legacy imports would read a separate theme and localization family.
The import change makes theme lookup, selection menus, and scrollbars use the
same UI types as the host application. Markdown parsing and rendering logic are
otherwise unchanged; no compatibility bridge is introduced.

Dependency resolution, analysis, and application runtime regression tests are
performed from the root app. Verify dark/light inherited styles, Chinese/English
selection menus, code/table scrolling, and custom context-menu builders.

For a future upgrade, inspect the next stable upstream release for native
`material_ui` / `cupertino_ui` support. Replace this copy and remove the local path
dependency once the host and renderer use the same UI types and the runtime
regressions pass. Do not switch to a prerelease solely for this migration.
