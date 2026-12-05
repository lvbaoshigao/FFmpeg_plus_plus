# Interactive glass bottom navigation

The existing shared navigation has been enhanced in place. The application still
owns selection, routing, callbacks, page caching, and secondary-page drafts.
No alternative destination bar or replacement navigation state was introduced.

## Shared architecture and screen audit

All live bottom destination/tab bars share [AppLiquidTabBar](../lib/widgets/liquid_glass_mobile_nav.dart).

| Caller | Destinations | Preserved owner and behavior |
| --- | --- | --- |
| AppShell → LiquidGlassMobileNav | Projects, Queue, Configs, Settings, optional Plugins | AppState and PageController; stable destination IDs 0, 1, 2, 3, 5; plugin-disable reconciliation and cached pages |
| ConfigLibraryPage | Nodes / Quick | Local tab index; 152px selector, custom capsule geometry, left/right handed placement and content clearance |
| MobileAiProviderDetailPage | Basic / Models for new or existing providers | Local tab index and unsaved provider draft; also used by desktop windows narrower than 700px |

The optional left/right MobileNavRail, desktop Sidebar, and desktop top selectors
retain their existing layout. LegacyPipelinePreviewPage's Close / Convert footer,
Quick Config's Save/Next actions, model editor Cancel/Done, provider model
Fetch/Add/Clear actions and editor controls are action footers, not destination
bars. No new bottom bar was added to these pages.

AppLiquidTabBar retains both existing rendering branches: the ordinary styled
glass bar and the explicitly enabled hosted liquid lens. The original relative
horizontal-drag commit calculation is retained. Contact first previews the touched
item; once the drag recognizer wins, the spring follows the same fractional
relative target that release commits. This also holds when contact starts on a
different item from the current selection. Optical previews never commit routes.
Interception runs before the existing callback; semantic and keyboard activation
continue through the same activation method.

## Continuous response

[GlassNavMotion and GlassNavLens](../lib/widgets/liquid_glass_nav_motion.dart)
provide visual motion for the ordinary shared bar. Two disposable unbounded
AnimationControllers use mass-1 SpringSimulations: selection has stiffness 700,
damping 42; pressure has stiffness 430, damping 30. Retargeting starts from the
current displacement and velocity, including after rapid reversal. No animation
future is awaited, so interruption does not surface TickerCanceled errors.

A pointer Listener observes contact outside the gesture arena and never invokes
navigation callbacks. Contact activation ramps continuously. The selected glass
expands about 8% horizontally and 9% vertically, with a small velocity-dependent
stretch. Cached icon and label subtrees receive Gaussian falloff magnification,
capped below 1.06; layout, hit targets, icons and labels remain intact. Mobile
foreground colors transition over 300 ms, independently of the position spring.

At release, pressure springs to zero and the optical preview settles at the
parent's accepted index. A small bounded overshoot stays within the original
capsule. Pointer routes can outlive removed render objects, so disposal clears
contact ownership before disposing tickers; late move/up/cancel events are ignored.

The hosted [DropletTrack](../third_party/liquid_glass_tab_bar/lib/src/droplet_track.dart)
was enhanced in place with selection and pressure springs and restrained positive
content magnification. Tap, preview, interception, same-index callbacks, drag
commit, and cancellation rules remain intact. The affine backdrop magnifier paints
before both icon-color rows, preventing an enlarged inactive silhouette behind the
selected icon. Measured release velocity expires after 150 ms without movement,
so a paused drag does not kick in the previous movement direction. Pointer
callbacks after removal are guarded before reaching disposed controllers.

Reduced motion and high contrast remove deformation, magnification and live
optics, retain the existing contrasting materials, and apply selection immediately.
Foreground color transitions also become immediate in these modes.

## Actual backdrop optics and limits

Compatibility was checked against Flutter 3.50.1 / Dart 3.14.0. The project's
Flutter and dependency constraints were not changed.

ImageFilter.shader is supported only with Impeller. Its first vec2 uniform is
overwritten with the captured texture dimensions and sampler 0 is the backdrop.
A filter's captured texture coordinates cannot simply be assumed to be the bar's
local coordinates in nested, translated and saveLayer compositions. The shared
bar therefore uses the public RawMagnifier instead of introducing a custom shader
that guesses screen origins.

Both rendering branches now use the same [GlassBackdropLens](../third_party/liquid_glass_tab_bar/lib/src/backdrop_lens.dart).
Flutter implements its RawMagnifier with a clipped BackdropFilterLayer and
ImageFilter.matrix: it magnifies actual live background pixels. The clear center
rises continuously from 1.0 to **1.28×** under contact, replacing the previous
1.08× ordinary / 1.06× hosted profile in response to the supplied convex-magnifier
reference. The rounded footprint follows the interaction, stays inside the
capsule, and uses a focal offset that vanishes at zoom 1. Foreground icons and
labels retain their separate small pulse, capped below 1.06. Under contact the
ordinary selection wash falls to half strength so it does not hide the lens.

On Impeller, the shared lens adds the existing liquid_glass_renderer nonlinear
edge pass **before the icon rows**. It remains gated to Android/iOS, preserving
the app's desktop fallback policy. The edge band is about 6% of the short side
(capped at 3 logical pixels, converted to physical pixels for the renderer), with
zero added blur, transparent tint, saturation 1, refractive index up to 1.30, and
restrained chromatic aberration 0.018. The hosted bar no longer applies another
optical shader over its icons. Its top decoration retains surface reflection.

On Skia, the lens keeps one seamless **affine approximation**, with a thin painted
cool/warm rim. It does not bow lines or separate scene RGB channels. The painted
rim is reflection, not physical dispersion. Nested magnifier rings were avoided
because their scale transitions create seams. The supported nonlinear path was
not verified on the available Linux software renderer; blur, tint and painted
reflections alone are not reported as refraction.

The ordinary pressure lens paints after the existing backdrop blur and before
foreground tint, selection, icons and the rim. It stays outside the foreground
opacity layer and is suppressed while glass fades. At rest, it adds no magnifier
backdrop layer. Opaque desktop tracks skip the filter, which their solid fill
would hide. No scene screenshots, background image caches, new shader assets or dependencies
were added. The supported vendor renderer generates small geometry masks; those
are not scene captures. Skia retains one active matrix-filter lens and no added
blur pass.

## Verification results — 2026-12-05

| Check | Result |
| --- | --- |
| Relevant regression run, 18 test files | 168 passed |
| AppShell motion/screenshot and desktop dialog preview tests | 2 passed |
| Complete convex surface pixel cases | 3 passed; light/dark and DPR 1/2 |
| Reference before/held comparison | 1 passed; real production optical components over Hello/grid |
| Modified optical shader | Compiled for SkSL, GLES, GLES3, Vulkan and Metal; all exit 0 |
| Changed Dart files, including the shared lens and related tests | No analyzer issues |
| Full Flutter analysis with --no-fatal-infos | Exit 0; zero errors, zero warnings, 166 pre-existing informational lints |
| Native Linux debug build | Both the review AppShell target and the normal application target built successfully; normal target restored |
| Native rendering | Actual 390×844 Flutter window on Xvfb using the software renderer; screenshots and a 10-second screen recording |

Default fatal-info analysis remains nonzero because of the repository's existing
informational lints. No new analyzer issues remain in changed Dart files.

The 23 focused interaction/pixel cases cover pressure ramp, localized magnification,
fractional drag preview matching release, natural settling, rapid reversal,
interception, cancellation/repress, semantics, reduced motion, high contrast,
disposal during active contact, cached icon builders, secondary page content and
draft preservation, hosted icon halos, and paused hosted release velocity.

Three native pixel cases isolate the production optical layer from blur, tint
and reflection. They verify an asymmetric background marker enlarges and moves
away from the focal point, foreground geometry stays fixed, pixels outside the
lens stay unchanged, and release exactly restores the scene. These run at DPR 1,
a translated nested origin, and DPR 2. A separate hosted pixel test rejects
inactive-color halos around selected content. Three additional complete-surface
cases retain the actual sigma-8 blur, wash and pressure selection, then measure
1.22–1.34× marker enlargement using relative contrast. They repaint only the live
background while the same held lens remains mounted: an 8px scene movement must
produce about 10.24px optical movement. Foreground geometry and pixels outside
the aperture stay fixed; release restores the complete resting scene.

Verified main destinations are Projects, Queue, Configs, Settings and Plugins.
The refreshed native pointer sequence exercised all five destinations and the
configuration library's secondary selector.
The configuration library was checked in both handed placements by widget tests;
native hold/release switched Nodes to Quick and changed the page content.
AI provider details were tested for new-provider unsaved drafts on mobile and
existing-provider Models on narrow desktop. Existing tests also cover page
synchronization, plugin state, labels, keyboard activation, cached wallpaper,
safe areas, large text, landscape geometry and queue interactions.

The first resumed test attempt exhausted the data volume's temporary space.
A repeat using TMPDIR=/tmp and concurrency 1 completed successfully. This was a
test-environment storage issue. The run also caught and fixed late pointer events
accessing disposed controllers, a preview/commit mismatch, hosted icon ghosting,
and stale release velocity after a paused drag.

## Reproduction and evidence

Run from ffmpegpp_gui:

```sh
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub --concurrency=1 \
  test/liquid_glass_interaction_test.dart \
  test/liquid_glass_hosted_interaction_test.dart \
  test/liquid_glass_lens_pixels_test.dart \
  test/liquid_glass_convex_surface_test.dart \
  test/liquid_glass_secondary_interaction_test.dart \
  test/liquid_glass_capsule_nav_test.dart \
  test/liquid_glass_capsule_material_test.dart \
  test/liquid_tab_bar_theme_test.dart \
  test/mobile_nav_labels_test.dart test/mobile_nav_drag_test.dart \
  test/navigation_highlight_test.dart test/plugin_navigation_test.dart \
  test/wallpaper_navigation_reuse_test.dart test/mobile_glass_redesign_test.dart \
  test/mobile_glass_readability_test.dart test/mobile_glass_surface_redesign_test.dart \
  test/selection_highlight_test.dart test/queue_interactions_test.dart \
  test/widgets_disable_animations_test.dart
```

The [convex reference comparison](../preview/liquid-glass-convex-comparison.png)
shows the same Hello/grid scene at rest and held. It uses the production
MobileGlassSurface / GlassNavLens with a clear blur-2 preset for legibility. The
normal sigma-8 profile is verified separately by the three full-surface cases.
Regenerate it with `flutter test --no-pub --dart-define=CAPTURE_LIQUID_GLASS_REFERENCE=true test/liquid_glass_convex_surface_test.dart`.

To regenerate the deterministic AppShell raster sequence:

```sh
flutter test --no-pub --dart-define=CAPTURE_LIQUID_GLASS_MOTION=true \
  test/mobile_glass_preview_test.dart
ffmpeg -y -framerate 25 -i preview/liquid-glass-motion-frames/frame_%03d.png \
  -filter_complex '[0:v]split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=sierra2_4a' \
  -loop 0 preview/liquid-glass-interaction.gif
```

The test records 84 frames at 25 fps: hold, drag, release and rapid switching.
Assertions require a live pressure lens and that the preview reaches the expected
destination before release. [AppShell motion GIF](../preview/liquid-glass-interaction.gif)
is a Flutter test raster sequence. [Native window recording](../preview/liquid-glass-native-verification.mp4)
is a 10-second capture of the running Linux Flutter application with the same
AppShell and pages, using a temporary entry point for mobile geometry. The
refreshed native run showed a plain background, so it verifies input and settling;
background optical detail is established by the complete-surface pixel tests,
Hello/grid comparison and AppShell test raster. The recording does not contain
a separate navigation implementation.

Native captures: [rest](../preview/liquid-glass-native-rest.png),
[hold](../preview/liquid-glass-native-hold.png),
[drag](../preview/liquid-glass-native-drag.png),
[Config Library](../preview/liquid-glass-native-config.png),
[secondary hold](../preview/liquid-glass-native-secondary-hold.png), and
[Quick after release](../preview/liquid-glass-native-secondary-quick.png).

There is no attached Android/iOS device or available emulator. Mobile Impeller
output, shader warmup, hardware GPU cost, 60/120 Hz frame budgets and long-running
battery/memory behavior remain to be measured on hardware. The Linux screen
recording and deterministic tests are not a mobile performance benchmark.
The optional vendor track also retains its pre-existing LTR coordinate assumption
and lack of primary-pointer ownership for simultaneous touches; those input rules
were not redesigned in this enhancement.

## Files changed

- Production motion and shared material: [shared tab bar](../lib/widgets/liquid_glass_mobile_nav.dart),
  [motion/lens helper](../lib/widgets/liquid_glass_nav_motion.dart),
  [glass material](../lib/widgets/liquid_glass_fallback.dart).
- Optional hosted branch: [DropletTrack](../third_party/liquid_glass_tab_bar/lib/src/droplet_track.dart)
  [shared optical profile](../third_party/liquid_glass_tab_bar/lib/src/backdrop_lens.dart),
  [hosted reflection](../third_party/liquid_glass_tab_bar/lib/src/tab_bar.dart),
  [package export](../third_party/liquid_glass_tab_bar/lib/liquid_glass_tab_bar.dart),
  and [vendor notes](../third_party/liquid_glass_tab_bar/VENDOR.md).
- The shared edge shader also corrects the GLES sampling-vector Y orientation in
  [final optical shader](../third_party/liquid_glass_renderer/lib/assets/shaders/liquid_glass_final_render.frag);
  geometry lighting retains its original direction. Details and backend compilation
  commands are in the [renderer vendor notes](../third_party/liquid_glass_renderer/VENDOR.md).
- Focused tests: [interaction](../test/liquid_glass_interaction_test.dart),
  [hosted interaction](../test/liquid_glass_hosted_interaction_test.dart),
  [backdrop pixels](../test/liquid_glass_lens_pixels_test.dart),
  [complete convex surface](../test/liquid_glass_convex_surface_test.dart),
  [secondary pages](../test/liquid_glass_secondary_interaction_test.dart),
  [navigation contract](../test/liquid_glass_capsule_nav_test.dart),
  [glass material pixels](../test/liquid_glass_capsule_material_test.dart),
  [hosted theme](../test/liquid_tab_bar_theme_test.dart), and
  [AppShell captures](../test/mobile_glass_preview_test.dart).
- The resumed worktree also retains the earlier four-line [task-card callback fix](../lib/widgets/task_card.dart)
  required to compile the existing UI; no additional task-card changes were made
  during this continuation.
- Screenshots, the raster GIF, PNG motion frames and the native recording are in
  the preview directory, with primary artifacts linked above.
