# oc_liquid_glass vendor

Local copy of `oc_liquid_glass` 0.3.0, resolved by the app dependency override.
The MIT license is retained. Existing Dart-side coordinate, shader caching,
repaint, and uniform fixes are preserved.

## GLES texture-origin compatibility

Newer Impeller engines store GLES textures top-down and define both
`IMPELLER_TARGET_OPENGLES` and `IMPELLER_OPENGLES_UNFLIPPED_DEPRECATED`.
The backdrop sampler in `shaders/liquid_glass.frag` only flips Y when the GLES
macro is present and the newer engine macro is absent. This prevents vertical
mirroring on current Flutter while retaining legacy GLES behavior.
Metal, Vulkan, and Skia do not enter this branch. No desktop shader path is
enabled by this change.

Verify with the local SDK `impellerc` for SkSL, GLES, GLES3, Vulkan, and Metal.
Check preprocessing with legacy GLES (only the GLES macro), modern GLES (both
macros), and other backends (neither macro). Then compare an asymmetric backdrop
on actual GLES and Vulkan/Metal devices; compilation does not establish visual
correctness or fix any independent backdrop-coordinate issue.
