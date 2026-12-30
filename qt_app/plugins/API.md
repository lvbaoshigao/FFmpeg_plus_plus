# Qt plugin catalog and declarative themes

Link `ffmpegpp_ui_plugins` and include `plugins/plugin_catalog_service.h`. The namespace is `ffmpegpp::plugins`. The target supports root add_subdirectory and standalone configuration. It reuses the existing BackendClient and original native plugin_capabilities, plugin_set_root and plugin_invoke actions. It adds no backend interface or interpreter.

## Host integration

Create one CatalogService for the window and retain the shared BackendClient while a worker calls refresh(backend.get(), options). refresh blocks on bounded backend futures and must run off the GUI thread. CatalogOptions defaults to featureEnabled=false and root empty. No backend call or directory access occurs in that state. The default `CatalogOptions::appVersion` comes from `plugins/host_version.h`. The Qt editor, local installer and marketplace share the same plugin host contract (6.0.0-beta3, API 1). The `root` option must explicitly name an existing absolute Flutter-compatible plugin installation directory containing registry.json and packages/v_UUID/. There is no implicit scan, installation, migration, permission grant, registry write or home-directory fallback. The window may remember a root but must require explicit feature activation on startup.

At refresh start, immediately clear the editor's catalog and call service.clear() on the GUI thread, then schedule refresh. clear() revokes current entries and invalidates any in-flight publication. refresh itself also clears before doing I/O. snapshot() returns a copy under a mutex. The returned revision is a generation; the window must reject results from an earlier UI request, and must avoid re-enabling entries after a disable/root-change action. Each snapshot carries entries and diagnostics with pluginId/code/message. Use an empty catalog whenever feature state or installed files change, and refresh explicitly. The service does not watch the installation directory. A snapshot is evidence for that validation revision, not an indefinite filesystem lease.

Serialize root configuration and refresh for a shared backend; its existing plugin root belongs to the native session. Keep the service and backend alive until worker completion. Cancellation revokes publication; it does not terminate an already admitted bounded native metadata request. No GUI callbacks or QObject ownership cross the worker boundary.

Each CatalogEntry has pluginId, nodeId, pluginVersion and a normalized original declaration in definition. Node schema fields are fields, with default/min/max/options; schema_version, IO, input_types, output_type, IsLogic, category, output_policy, localizations and connection_rules follow the Flutter contract. definition additionally contains host-derived plugin_version for the existing ConnectionPolicy. Map entries to logic::EnabledPlugin and use the same revision for the node library, property editor and connection policy. Construct saved node envelopes using _plugin{id,node,version,schema_version,snapshot}; the saved snapshot never grants availability. Verify exact plugin version and schema version against the current entry before allowing editing. Use the declaration's fields for form construction and current policy for connection validation.

## Host actions, language packs and settings

The home page opens the plugin browser directly. Press Enter on `/plugin` to open installed plugins, `/plugin NAME` to find a plugin by name or ID, or `/plugin update` to check the selected catalogs. Updates require a separate install confirmation. An unavailable source is reported separately from a version mismatch. The browser can skip malformed entries in a valid index. It rejects duplicate IDs, unsupported index versions and repository identity changes.

The [Studio Tools example](../../plugin_sdk/examples/studio-tools/manifest.json) demonstrates the `host_nodes.v1` contract. Each declarative node accepts and returns video. `video.crop` uses integer `crop_x`, `crop_y`, `crop_w` and `crop_h` parameters. `editor` set to `visual_crop` opens the same visual selector as the built-in node. `video.flip` accepts `axis` with `horizontal` or `vertical`. The Qt task compiler resolves these actions against the current enabled declarations. Arbitrary WASM nodes still require a separate execution adapter. Saved node metadata cannot authorize an action. A package restricted to another operating system can only be stored disabled after explicit confirmation.

An enabled package can declare a named settings group with `settings.v1`. Matching validated values seed newly created host nodes. Language packs use `language_packs.v1`. Qt looks up its supported key subset in [language_keys.inc](../app/language_keys.inc), then falls back to a built-in language. The selection records both the plugin ID and locale.

## Qt host tool availability

The SDK, native backend and Qt integration expose separate capabilities. Installing a package and loading its node metadata establishes editor availability. Queue execution requires a host execution adapter.

This Qt branch exposes exactly two declarative host operations, `video.crop` and `video.flip`, and one declarative editor, `visual_crop`. The property panel opens that editor in response to a user action. WASM code has no general method for opening software windows.

| Software feature | Qt plugin integration | Contract and verification |
| --- | --- | --- |
| Video crop and mirror | Executable declarative host nodes | `host_nodes.v1` and the two operations above. Live declarations and parameters are revalidated before compilation. `pluginHostContributions` covers plans, settings defaults, disablement and stale metadata. |
| Visual crop window | Reuses the built-in modal selector | `editor: visual_crop` exposes the property-panel button. Apply writes four fields as one undoable graph command. Cancel keeps the graph unchanged. `pluginVisualCropUsesHostWindowAndCommitsOneUndoableEdit` exercises this UI path. |
| New node declarations | Available in the library and property panel | Schema 1 supports boolean, integer, number, string and select fields, one media input and one output, localized labels and declared connection rules. |
| Theme parameters | Available through explicit selection | Seed and surface colors, foregrounds, radii, fonts and animation preferences follow the accepted field table below. Qt accepts Material. Wallpapers, arbitrary stylesheets and mobile glass parameters remain unavailable. |
| Additional interface languages | Available for mapped string keys | `language_packs.v1` supports locale, fallback and direction. Unmapped strings retain built-in translations. Disabling a package revokes its language selection. |
| Independent settings | Available in plugin preferences | `settings.v1` supports five field types. Validated values are provided to metadata requests and matching host-node defaults. |
| WASM metadata | Available through the native runtime | Qt calls `Basic_info` and `Node_info` under package, permission, memory and execution limits. `plugins_catalog` includes a real SDK WASM fixture. |
| WASM node execution | Qt queue adapter remains unimplemented | `Node_execute` and `Node_editor_add` are ABI exports. Validated WASM nodes can be retained and edited. Queue execution returns an explicit missing-adapter error. |
| FFmpeg plans | Native backend available, Qt guest execution integration pending | `plugin_ffmpeg` validates bounded `ffmpeg.execute` plans for allowed scale, crop, rotation, flip, color, audio and visualization filters. The host supplies executables and media paths. |
| Loudness, silence and automatic crop analysis | Native backend and SDK available, Qt continuation integration pending | `plugin_analyze` and `media.analyze` support three analyzers. The Qt catalog rejects `media_analysis.v1` until an execution adapter exists. Native tests exercise real FFmpeg/FFprobe. |
| Media information | Host-owned source context | The editor probes the bound source and passes measured dimensions to visual crop. This Qt host has no general guest `probe` method. |
| File and HTTP continuations | Qt execution handlers remain unimplemented | Permissions require exact grants. A grant does not create handlers for `file.read`, `file.write` or `http.get`. WASM has no WASI or direct platform imports. |
| Other dialogs, menus and homepage commands | No general plugin registry | The crop editor is the current reusable window declaration. Other windows and search commands have no plugin contribution declaration. |
| Batch, subtitle, concatenation, queue, log and AI tools | No general plugin tool-call interface | Built-in tools and the external MCP service retain their own interfaces. Their presence does not expose them to WASM plugins. |
| AI profiles, icon packs and agent-skill package contributions | Unavailable to this Qt plugin catalog | Nonempty `ai_configs`, `icon_packs` and `skill_packs` contributions return `capability_unavailable`. The separate skill-browser UI provides no plugin API. |
| Platform, version and lifecycle controls | Enforced at install and activation | Incompatible systems require explicit force-install confirmation and remain disabled. Other checks remain mandatory. Updates, rollback, disabled nodes, package changes and dependencies are rechecked. |

Use the target host's advertised capabilities when selecting SDK examples. Unsupported execution preserves the saved graph and reports the missing integration.

## Marketplace eligibility

The application exposes `ffmpegpp::app::extensions::moduleStatus(module, installed)` through [extension_settings.h](../app/extension_settings.h). Pass one object from `ExtensionService::catalogReady` and a snapshot from `installedPlugins(root)`. This call performs no network or filesystem access. The result distinguishes an available installation, a newer release, an already installed equal or newer version, an API or host version mismatch, unsupported source-only distribution and invalid metadata.

Use `canInstall(status)` to enable the action for a fresh install or an update. `ExtensionService::installModule` rechecks the local version before requesting any release files. The installer verifies the package identity and version under the existing installation policy. New packages remain disabled until the user grants the requested permissions. The `app_settings` suite covers these paths with a simulated repository and an isolated installation directory.

## Monet colors

Qt uses one Monet color system. The shared preset ID remains `material`. A plugin supplies seed colors for this system. Qt takes the initial system accent from its platform palette before installing the application style, with Ocean blue as a fallback. Users can instead select a built-in color under **Settings → General → Monet color source**. Switching to a built-in color preserves the last plugin seeds so the user can switch back.

The desktop computes tonal scales in CIELAB with the sRGB D65 white point. It reduces chroma to fit the display gamut while preserving hue and lightness. This desktop algorithm generates the page, panel, foreground, action and selection colors. Exact shades can differ from Android's system palette. The preview and the running interface use the same `monetPalette` function.

The [Material Studio example](../../plugin_sdk/examples/material-theme/manifest.json) contains two palettes and localized names. From the repository root, build an importable package with the SDK.

~~~sh
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/material-theme --output /tmp/material-theme.fppplugin --self-test
~~~

Import the package from the installed plugins view and explicitly enable it. Open **Plugin themes** in plugin details or **Settings → General**. Applying a preset copies its colors and optional modes to local preferences. The host derives readable text, focus and selection tones from those colors. **Reset colors** removes saved plugin colors and restores the system accent. It preserves the canvas and interface modes. A missing background keeps the previous canvas setting, and 'global' copies the resulting interface mode once. No plugin needs to run when the application restarts.

A theme-only package can omit both `module` and `Node_info`. It needs no permissions, network connection, extra capability or WASM runtime. A mixed package still has to pass every check for its nodes and dependencies.

The manifest can declare up to 64 `themes`. Each entry has `kind` set to `ffmpegpp.theme`, `schema_version` set to 1, an ID unique within the package, a name and at least one entry in `values`. Names accept plain text or a map of 1–32 locale tags to names. The host resolves the full locale, then its parents, English and finally an available translation. Qt accepts the following subset of the [shared schema](../../plugin_sdk/schema/theme.schema.json).

| Field | Accepted values |
| --- | --- |
| `theme_preset` | `material` |
| `theme_color` | Opaque `#FFRRGGBB` |
| `theme_color2` | Opaque `#FFRRGGBB` or `null` |
| `use_theme_color`, `dark_mode` | Boolean |
| `page_color`, `surface_color`, `raised_color`, `text_color`, `muted_color`, `outline_color`, `accent_color`, `selection_color`, `focus_color` | Opaque `#FFRRGGBB` |
| `card_radius`, `control_radius` | Integers from 0 to 32 |
| `pure_black_background`, `disable_animations` | Boolean |
| `font_size`, `font_weight_index`, `font_family` | 12–24, integer 0–4, installed font name |
| `canvas_bg` | `global`, `gray`, `black` or `white` |

Omitted fields keep their current values. Providing `theme_color` enables custom colors unless the same declaration sets `use_theme_color` to `false`. Turning custom colors off preserves both seeds for later use. The secondary color accents the home screen's configuration card on Qt and sets the gradient endpoint on Android. A `null` value for `theme_color2` clears only the secondary color. The preview swatches show the tones adjusted for the resulting background.

Qt rejects unsupported fields and presets, including mobile surface controls, wallpapers and arbitrary stylesheets. An unsupported contribution prevents activation of the entire package. In particular, the SDK's `theme-ai` example targets hosts that implement additional capabilities.

When the user enables the plugin system, call `ffmpegpp::app::extensions::enabledPluginThemes(root, locale)` to read the available declarations. This function checks the stored manifests, package files, grants, settings and dependency graph without invoking WASM or applying any settings. Treat a validation error as an unavailable selection. Before applying a preview, re-read the list for the active root and match `pluginId`, `directory` and `id`. Upgrades and rollbacks start disabled. Disabling or removing a package revokes its declarations from the next lookup.

## Validation boundary

Registry format_version=1 and boolean record.enabled are authoritative, together with granted_permissions and disabled_nodes. Registry/package version directories must be unique. Manifest and module paths are bounded, portable relative paths. Files and all path components reject symbolic links and special files; the explicit root and its ancestors also reject links. Registry is bounded to 8 MiB/256 plugins, manifest JSON to 256 KiB, module to 8 MiB, JSON nesting to 64, and duplicate JSON object keys are rejected. Disk manifest must equal the registry manifest and SHA-256 of module bytes must equal module_sha256, both before and after metadata verification. Registry bytes must remain unchanged throughout validation.

Active manifests validate format/API, semantic versions (including prerelease and arbitrarily large version components), app comparator ranges, supported capabilities, node schema, defaults, I/O, selectors, limits, settings, permission origins and exact granted permission set. Enabled dependencies must exist, match version constraints, be acyclic and independently pass verification. Failed dependencies prevent dependent publication. Per-plugin errors exclude that plugin and its dependents. A missing WASM runtime blocks modules and their dependents. Registry structural errors produce an empty catalog. Disabled plugins and disabled nodes never publish. A malformed graph or arbitrary manifest enabled flag cannot authorize entries.

For enabled packages with modules, the native runtime must advertise available=true and API 1. Basic_info and Node_info run from the checked installed module under declared backend limits. Basic_info compares canonical host metadata. Node_info must contain exactly the same node IDs and canonical declarations, allowing node order differences but no duplicate IDs. Metadata responses cannot request host continuations through this service. No file/network permission is executed here.

The node catalog supports the settings/default_color/file_context/optional_output/connection_rules/host_nodes/plugin_languages/language_packs v1 capability declarations. Nonempty AI, icon pack and agent-skill contributions and unsupported required capabilities such as `theme_wallpaper.v1` produce `capability_unavailable`. The catalog's node entries describe editor availability. Plugin task execution is outside its scope.

The installation root is trusted host registry state, not guest-writable private plugin data. Hashes detect package changes against the registry; they are not signatures and cannot authenticate an attacker who can replace the registry and package together. The service revalidates when asked and fails closed for changes it observes; the existing native backend remains responsible for safe module opening and execution limits.

## Reproduce

~~~sh
cmake -S qt_app/plugins -B .qt-build/continue-catalog-on -G Ninja -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_ENABLE_PLUGINS=ON -DBUILD_TESTING=ON
cmake --build .qt-build/continue-catalog-on --target ffmpegpp_plugin_catalog_tests --parallel 2
ctest --test-dir .qt-build/continue-catalog-on -V -R '^plugins_catalog$'
~~~

The standalone build defaults plugins ON and builds the original backend. Test fixture generation copies the SDK include/tools/audio-gain example into the binary tree, compiles WASM, runs its 16-case Node ABI suite, and creates a Flutter-format installation. SDK source paths are read only. Reusable root: .qt-build/continue-catalog-on/fixtures/installation; compiled module: .qt-build/continue-catalog-on/fixtures/audio-gain.wasm; package: .qt-build/continue-catalog-on/fixtures/audio-gain.fppplugin. The root is generated test installation state; product integration must still call this provider with the original CAbiBackend, rather than injecting its manifest.

Configure .qt-build/continue-catalog-off separately with -DFFMPEGPP_ENABLE_PLUGINS=OFF, then use the same target, parallel limit and CTest expression to exercise the real backend unavailable branch. Controlled transport cases exercise malformed metadata, permissions, schema, path, dependency and revocation policy only. They do not prove WAMR behavior. The original C ABI backend case proves actual Basic_info/Node_info invocation of the newly compiled SDK WASM. Main-window end-to-end and release deployment are separate team acceptance tasks.
