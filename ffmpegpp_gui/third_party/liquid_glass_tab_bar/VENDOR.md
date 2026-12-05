# Vendored: liquid_glass_tab_bar 0.1.0-dev.10

Upstream: https://github.com/KananTaghili/liquid_glass_tab_bar (pub.dev
`liquid_glass_tab_bar` `0.1.0-dev.10`). Vendored from the pub cache
(`lib/`, `pubspec.yaml`, `LICENSE`, `CHANGELOG.md`, `README.md`) with the local
Material imports migrated to the official `material_ui` package and the minimum
Dart/Flutter SDK constraints raised for that package. The app resolves it through
a `dependency_overrides` path entry in `pubspec.yaml`.

## Why vendored

The upstream bar hard-codes iOS 26 neutral colors: bar glass
`white@0.68` / `black@0.35`, resting capsule `black@0.05` /
`0xFF909090@0.25`, lens `white`. The app's own liquid-glass theme
(`MobileGlassSurface`, `NavGlassShell`) instead uses the neutral glass
palette (`AppNeutralSurface` / `#FAFAFA`) and optionally follows the
theme seed color (`glassFollowTheme` + `useThemeColor`). With the hosted
bar, the mobile bottom-bar selection mask therefore did not match the
app's liquid glass theme.

## Patch (minimal, opt-in)

`LiquidGlassTabBarStyle` gains three nullable color fields:

- `barTint` — tint of the bar's own glass surface (`GlassSurface`),
- `capsuleTint` — fill of the resting selection capsule (below items),
- `lensTint` — tint of the interactive glass droplet lens (above items).

All three default to `null`, which keeps the exact upstream colors, so
existing users of the package are unaffected. `GlassSurface` accepts
optional `tint`/`rim`; `_restCapsule`/`_lens` in `tab_bar.dart` consume the
style fields. The app (`AppLiquidTabBar` in
`lib/widgets/liquid_glass_mobile_nav.dart`) fills them from the same
palette as the rest of the mobile glass UI.

Files touched: `lib/src/style.dart`, `lib/src/glass_surface.dart`,
`lib/src/tab_bar.dart`. No behavior change unless the new fields are set.

## Verify

```
cd ffmpegpp_gui
flutter pub get --offline
flutter analyze third_party/liquid_glass_tab_bar/lib lib/widgets/liquid_glass_mobile_nav.dart
flutter test test/mobile_glass_redesign_test.dart test/mobile_nav_drag_test.dart
```

`mobile liquid indicator keeps the hosted droplet bar` must still find
`LiquidGlassTabBar` (the droplet interaction is unchanged); tests in
`test/liquid_tab_bar_theme_test.dart` assert the themed colors are passed
when the app opts in.

## Local visual-motion patch

`lib/src/droplet_track.dart` retains the upstream tap, preview, action-intercept,
same-index tap, drag-commit, and cancellation paths, but uses unbounded
`SpringSimulation` controllers for selection and continuous pointer pressure.
Retargeting starts from the live position and velocity; drag release carries its
measured slot velocity into the settling spring. That velocity expires in the
existing 150 ms stationary timer, so a paused drag releases without a stale kick.
Late pointer events after removal are ignored before touching disposed tickers.
The spring state is not clamped
(the small physical overshoot is intentional), while values used for curves and
visual pressure are sanitized/clamped.

The active droplet also draws a localized `RawMagnifier` before both icon-color
rows. It samples only the scene and keeps the two icon silhouettes aligned. Its focal offset applies the affine correction `(focus - center) *
(1 - 1 / scale)` so the touched source point remains under the same screen
point. The shared backdrop optics now use a 1.28x clear center to match the
convex-magnifier reference; Skia keeps one matrix filter and a restrained painted
rim, while supported Impeller adds the existing nonlinear edge shader before the
icon rows. The hosted top builder now paints reflection only, preserving sharp
foreground icons instead of applying another optical shader over them. Capsule growth remains modest
(8% horizontal, 10% vertical before existing minimum-height behavior), and the
selected item keeps a positive magnification capped at 1.06. The old 150 ms
hold-onset timer is removed; pointer up/cancel spring pressure back to rest.

The shared optic is `lib/src/backdrop_lens.dart`, exported from the package
entry point and used by both the app adapter and `DropletTrack`.
`lib/src/tab_bar.dart` keeps only the top reflection/tint decoration; the shader
lens moved before the icon rows. Navigation and callback semantics remain
unchanged.
