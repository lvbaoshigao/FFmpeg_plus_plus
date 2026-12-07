# Liquid Glass Widgets vendor

- Upstream: https://github.com/sdegenaar/liquid_glass_widgets
- Version: **1.17.3** (published release, not GitHub main).
- Archive: https://pub.dev/api/archives/liquid_glass_widgets-1.17.3.tar.gz
- SHA-256: `4b1d093122b35f71735b16470280d4c75dd17cfc84272edcec1aed7b4d5121ef`
- License: MIT; upstream `LICENSE` retained.

The archive checksum was verified before extraction. Runtime `lib/`, `shaders/`,
`ios/`, `LICENSE`, and `README.md` are retained. For this migration, the vendored
Dart sources replace Flutter SDK Material/Cupertino imports with the official
`material_ui`/`cupertino_ui` packages; shader, native, and widget behavior patches
are otherwise unchanged except for the local patches documented below.
`pubspec.yaml` records the direct UI dependencies and
Dart/Flutter minimums. Upstream examples, tests, documentation assets, and agent
skills are omitted. The path dependency follows this project's existing vendor workflow:
Dart registry socket requests failed against both the configured mirror and
`pub.dev`, while the official release archive was retrievable.

The upstream analyzer policy is retained separately from the release tag:
https://raw.githubusercontent.com/sdegenaar/liquid_glass_widgets/v1.17.3/analysis_options.yaml
This keeps upstream source under its own lint policy, without modifying the
application lint settings or suppressing analyzer errors.

Desktop integration uses only the lightweight shader path, with no background
screenshot source and no premium `ImageFilter.shader` pipeline. This is a
standard-quality approximation, not refraction of arbitrary underlying content.
Keep the existing fallback for initialization failure.

Validation from `ffmpegpp_gui/`:

```text
flutter pub get --offline
flutter analyze --no-pub
flutter build windows --release --no-pub
```

Revalidate all packaged shaders on Windows when upgrading, even if the runtime
does not select the premium path. Do not remove existing renderer overrides.

## Local patch: premium shader asset routing

`lib/src/engine/shaders.dart` keeps the two premium shader keys under
`packages/liquid_glass_widgets/` on every platform, including host-app widget
tests. `FLUTTER_TEST` alone does not mean the package owns the root asset bundle;
removing the prefix in a consuming application points at nonexistent root assets.

`MultiShaderBuilder` uses one package-first loader for both precaching and lazy
widget loads. Only native test environments retry the root-relative key after
the package-qualified load fails, retaining standalone package-test support.
Web and production native builds retain their existing package-qualified route.
The original package error and stack are reported if both test routes fail;
programs remain cached under their canonical requested keys. Shader code and
backend quality selection are unchanged.

Regression contract in the host application: await `initializeAppGlass()` from
`tester.runAsync`, require no framework exception, and verify both premium
`ShaderKeys` have non-null `MultiShaderBuilder.cachedProgram` entries. Run that
check in a fresh isolate so initialization caching cannot mask the regression.
Also cover package-local test assets with only root shader keys present and
confirm a missing asset reports the original error. Compiling the shaders alone
does not verify runtime bundle lookup.

## Local patch: bottom navigation page following

`GlassTabBar.bottom` accepts an optional caller-owned `PageController`. The
bottom layout forwards it to the indicator, whose narrow `AnimatedBuilder`
maps fractional logical pages to physical alignment (including RTL) without a
second position spring. Existing tab-pointer gestures keep their original
physics and callbacks; when no controller is supplied, behavior is unchanged.
Detached, unlaid-out, and multiply-attached controllers fall back to the accepted
selected index. The application caches tab content above the progress listener.

Host regression coverage: `test/mobile_nav_follow_test.dart` checks rapid page
reversals, library and themed appearances, interception, bar dragging, RTL,
reduced motion, high contrast, content reuse, and controller listener cleanup.
Run with `flutter test --no-pub --timeout 45s test/mobile_nav_follow_test.dart`.
