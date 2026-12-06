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

## Runtime checks

Run from ffmpegpp_gui:

```sh
flutter pub get --offline
flutter analyze --no-pub --no-fatal-infos
flutter run -d linux
```

In the running application, check hold, drag, release and rapid switching across
Projects, Queue, Configs, Settings and Plugins. Repeat with narrow windows, large
text, both themes, RTL and reduced motion. Check the configuration library's
secondary selector and keyboard activation as well as pointer input.

Measure mobile Impeller output, shader warmup, GPU cost, frame timing and sustained
memory behavior on the target Android/iOS hardware. Desktop rendering alone does
not establish those device properties.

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

