# FFmpeg++ · Qt Desktop Workspace

English | [简体中文](README.md)

Open **Tasks** from the home screen to import video, audio, or images. Use a node graph or Quick configuration to save a workflow for each source. Run the batch in the queue to produce one or more output files per source.

The `qt-ui-port` branch uses Qt 6 Widgets and C++20 with the C++17 backend through a C ABI. The maintained Flutter application lives on `main` and the native Android application on `mobile_UI`. See the [Qt feature matrix](qt_app/docs/parity-matrix.md) for current capabilities and execution limits.

## Workspace and navigation

- **Home** — Choose **Tasks** to import and process media or **Presets** to open Configurations. Select a project under **Recent files** or choose **Open…** to browse for a JSON graph. The About menu includes version information and acknowledgments.
- **Home search** — Click the search field in the title bar or press `Ctrl+S` or `Ctrl+K`. Type a partial name or keyword, use `/settings node` to find settings, or use `/recent intro` to search recent files. Type `/` to list commands. Press `Tab` to complete, use the arrow keys to navigate, and press Enter to open the file or settings panel. Press `Esc` to dismiss.
- **Menu keys** — Press the letter in parentheses to open any visible menu, such as `F` for File, `E` for Edit, or `V` for View. Text inputs and popups keep keyboard focus. Fit canvas defaults to `Ctrl+0`. Click a drop-down option to change it. Scrolling the page keeps the current value.
- **Create and open** — **File → New → Task…** opens the media picker. Processing waits until you start it. **File → New → Project** creates a tab in the separate node editor. **File → Open project…** and **Recently opened** switch to the existing tab if the project is already open.
- **Navigation** — Use the **Tasks** and **Queue** tabs to switch between the two pages. Click the back arrow at the top left or choose **View → Back to home**. The sidebar is hidden by default. Enable **View → Show sidebar** to use it, then collapse it to icons if needed. The app remembers your choice and always hides the sidebar on the home screen.
- **Settings and shortcuts** — Click the gear to the left of Minimize, then choose **Keyboard shortcuts**. Pick a page, find an action or key, record a shortcut and save. Clear a binding to disable it, restore one action or reset just the current page. Separate pages can reuse keys. Ctrl+N creates a project on Home and a tab in the editor. Workspace navigation keys apply across workspace pages. See the [shortcut guide in Chinese](docs/reference/shortcuts.md).
- **Bulk actions** — Press Ctrl+I in Tasks to invert selection, including filtered items. Ctrl+P pauses or resumes the queue. When idle, you can confirm clearing all queue entries. Source and output files stay on disk.

## From source to output

1. In Tasks, click the import icon or drop local media onto the page. Once probing finishes, filter by name or type. Press `Ctrl+F` to search.
2. Apply a JSON node file from a media card or choose **Edit** on the card or **More actions → Edit in node editor** to connect the source, processing nodes, and outputs. Use **Edit nodes** to change an existing workflow. To apply a template or node file to a batch, choose **Select tasks**, select the files, and click **Apply template to selected media**. Choose a template or node file and review the compatibility preview. **Apply and save** replaces the workflow for each compatible file.
3. For a linear workflow, use **More actions → Quick configuration** on the card. Choose **Save media plan and queue** to submit the current source. **Save as template** only saves a reusable configuration. In the node editor, choose **Validate flow** and check output paths before adding the job to the queue.
4. Click Play on a card to start one job, or start the selected workflows or all eligible workflows from Tasks. To queue jobs for later, use **More actions → Add to queue** or **Edit → Add all to queue** (`Ctrl+Shift+A`). If the app skips a source, check the reason and save edits, resolve pending drafts, or recheck the source file as needed.

Generic video nodes support scaling, flipping, rotation, color correction, sharpening and denoising. Audio extraction accepts time ranges from both Flutter and older Qt workflows.

## Queue controls

- **Task details** — Double-click a job or select one and press Ctrl+D to follow its steps, paths, output size, timestamps and errors. Changing the queue filter keeps the same job open.
- **Start all** (`Ctrl+Shift+S`) runs all eligible waiting jobs, including those outside the paused batch. After filtering, **Start selected** runs only the visible, eligible jobs in your selection.
- **Pause all** stops the queue from starting new jobs. Running FFmpeg steps finish first. Jobs then wait with their progress and intermediate files intact. Jobs on their final step finish and save their output. **Resume queue** continues only the paused batch. The start button on the Tasks page also changes to pause or resume as the queue runs.
- **Stop all** (`Ctrl+Shift+X`) cancels waiting jobs and requests cancellation of running jobs. You can cancel, retry, or remove individual jobs. Select a completed job to open its output file or folder.

Pause lasts for the current session. After restarting the app, start any remaining waiting jobs manually. Check the output of interrupted jobs before retrying them.

The executor rejects multi-source containers, logic gates and blocks, control connections, general WASM plugin nodes, and unsupported nodes or parameters. Enabled declarative `video.crop` and `video.flip` nodes can enter execution plans after live catalog validation. Editing, saving, validating, probing ports, and previewing paths do not start media processing.

## Editing and recovery

The node editor opens in a separate window with multiple tabs. Press Ctrl+Home to cycle through the sources in the current tab without changing zoom. Open the node library or properties panel from View to dock, float, or close it. A single click previews a library item. A double click or drag adds it to the canvas. The canvas supports copy, paste, undo, redo, select all, and delete. Text inputs retain their own editing shortcuts.

Save standalone graphs as JSON or exchange FPPX files with optional AES-128/256 encryption through the shared backend. Reopening the same document lets you recover a separate automatic draft. Use the Configurations page to manage templates without source paths, open recent documents, or import FPPX files. Select a template and press F2 to rename it in place. AI and MCP are optional. Local editing and processing work offline.

## Plugins and sources

Turn on **Enable plugins** in Settings and open **View → Plugins** in the workspace. Use **Installed plugins** to search your local collection or import a `.fppplugin` file. New installations are disabled by default. Review permissions before enabling a plugin. Validated plugin nodes are available in the editor once enabled. Declarative `video.crop` and `video.flip` nodes can run in the queue. General WASM nodes currently support editing and saving only.

Open **View → Plugin marketplace**. Click **Sources (S)** in the title bar or press S to select one or more sources, then choose **Load plugins** to fetch their indexes. You can add a GitHub repository or a `repo.json` file served over HTTPS. Right-click a custom source to edit or remove it. The default source cannot be removed. Search the marketplace by plugin, author, or tag. The marketplace checks the installed version and host and API compatibility before downloading. See the [plugin API](qt_app/plugins/API.md).

The small tag in the upper right corner of each marketplace card shows the required host version.

## Monet colors

Open **Settings → General → Interface → Monet color source** and select **Custom two-tone**. Click the primary or secondary color and use the picker or enter a six-digit hex code. Preview the change, then click **OK** to save or press Esc to cancel. The primary color highlights buttons and focus. The secondary color highlights selected rows and accents.

You can also choose System accent, Ocean blue, Jade, Violet or Amber. By default the app reads the accent Qt supplies at startup and falls back to Ocean blue if unavailable. Restart the app after changing your system accent. Light mode uses a white background. Dark mode defaults to dark gray and exposes a **Pure black background** switch. The node canvas has a separate background setting.

Menus, search results, settings, media cards and editor panels update together. In an open drop-down, a check mark stays on the current value while you hover over other options. Click an option to apply it.

Import and enable the [sample theme pack](plugin_sdk/examples/material-theme/manifest.json), then open **Settings → General → Plugin themes** or the plugin details to preview and apply a palette. You can switch back to **Plugin palette** even after disabling the plugin. **Reset colors** clears the custom pair and saved plugin colors and restores the system accent, keeping the interface and canvas modes.

## Local builds

Build the Qt desktop app through the repository-root CMake project. Install CMake 3.21+, Ninja, a C++20 compiler, Qt 6.8+, and zlib development files. CI pins Qt 6.8.2 with Core, Gui, Widgets, Svg, Concurrent, and Network. Tests also need Test. Linux requires Qt DBus, OpenSSL, OpenGL, and XKB development libraries. Deployment and packaging use Python 3. Full tests also need Node.js, Clang with wasm32 support, wasm-ld, FFmpeg, and ffprobe.

Run the [desktop script](build/build_desktop.sh) on the target OS from the repository root. It defaults to Release with the backend and WASM interpreter enabled, compiles with at most two processes, runs CTest, then installs and checks the result. Windows needs Git Bash with MSVC x64 configured. macOS needs Xcode command-line tools and Homebrew LLVM. See the [build help in Chinese](docs/build/index.md) and [script reference](build/README.md).

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" bash build/build_desktop.sh
```

Run artifacts/qt-stage/bin/ffmpegpp_qt on Linux or ffmpegpp_qt.exe in the same directory on Windows. Open artifacts/qt-stage/FFmpeg++.app on macOS. Keep the complete installation prefix or application bundle together. Backend and Qt plugins use relative installation paths. FFMPEGPP_LIB can override the backend for development.

Windows Actions builds bundled FFmpeg 8.0.2 from pinned sources. Source archives and media runtime use separate caches, and cache hits verify file digests. The media runtime has a 180 MiB size limit, with source and license files retained and counted separately. Linux uses system FFmpeg, and the DEB declares an ffmpeg dependency. macOS needs accessible FFmpeg and ffprobe executables, installed through Homebrew in CI.

### Debugging and testing on Linux

The root CMake options for the backend and interpreter default to OFF. Enable both explicitly for a full Debug development build.

```sh
cmake -S . -B .qt-build/debug -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_BUILD_BACKEND=ON \
  -DFFMPEGPP_ENABLE_PLUGINS=ON -DBUILD_TESTING=ON
cmake --build .qt-build/debug --parallel 2
ctest --test-dir .qt-build/debug --output-on-failure --no-tests=error
.qt-build/debug/qt_app/ffmpegpp_qt
```

CTest uses offscreen rendering by default. Screenshots go to .qt-build/debug/artifacts/qt. Set FFMPEGPP_RESUME_ARTIFACTS and FFMPEGPP_T3_ARTIFACTS at configuration time to change the output directories. To test without the interpreter, use a separate build directory and FFMPEGPP_ENABLE_PLUGINS=OFF. Qt queue execution limits for general WASM nodes still apply.

## GitHub Actions and packages

Trigger these workflows manually and select qt-ui-port.

| Workflow | Purpose |
| --- | --- |
| [Quality Gate](.github/workflows/quality.yml) | Debug builds and full regressions on Ubuntu 22.04 and 24.04 with plugins enabled and disabled, uploading test logs only |
| [Desktop Build (Manual)](.github/workflows/debug-build.yml) | Select a source ref and Windows x64, Linux x64, Linux ARM64, or macOS target, build Release, and retain only the EXE, DEB, or DMG installer for seven days |
| [Build & Release](.github/workflows/build-release.yml) | Validate the qt-version tag and commit, build Release installers for all four targets, retain artifacts for 14 days, and create a draft release, stopping if the release or draft already exists |

Installer workflows set FFMPEGPP_DESKTOP_TESTS=OFF. They skip test executable compilation, CTest, media execution tests, and application startup checks. Structural, dependency, and required-runtime-file checks still run. Complete runtime acceptance through local tests, the independent Quality Gate, and target-machine checks. macOS uses ad hoc signing. Distribution signing and notarization remain separate requirements.

All three workflows use sccache 0.23.0. Compatible cache families distinguish OS, architecture, runner image, Qt, compiler, build configuration, and plugin mode. Snapshots use the actual checked-out HEAD. New commits can restore the latest compatible snapshot. The object cache is capped at 512 MiB and excludes entire build trees and installers. Cache setup, restore, or service failures fall back to ordinary compilation. Linking, deployment, and compression still run. Actions logs and summaries show hit statistics. Qt SDK and Windows media tools have separate caches.

Installer filenames use the ffmpegplusplus prefix. Debian package, desktop entry, and icon names also use ffmpegplusplus. The DEB installs into /opt/ffmpegplusplus and keeps ffmpegpp as a compatibility command. The displayed application name remains FFmpeg++.

## Source and documentation

The [backend client API](qt_app/backend/API.md) covers requests and lifecycle management. The product manual also describes Flutter features. Refer to the Qt feature matrix above for the desktop implementation.

| Directory | Purpose |
| --- | --- |
| [qt_app](qt_app/) | Qt desktop application and regression sources |
| [server_cpp](server_cpp/CMakeLists.txt) | Shared native C ABI, FPPX, media operations, and plugin runtime |
| [plugin_sdk](plugin_sdk/README.md) | Shared plugin schemas, examples, and build tools |
| [docs](docs/index.md) | Product documentation and protocol references |

The original project code and SDK use the source-available [MIT + No Capture 1.1 license](LICENSE) (`LicenseRef-MITNC-1.1`). See Section 2 for exclusions and exceptions.

This branch includes a subset of Tabler outline icons under their original MIT license. See [third-party notices](THIRD_PARTY_NOTICES.md) for separately licensed components and attribution.
