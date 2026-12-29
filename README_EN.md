# FFmpeg++ · Qt Desktop Workspace

English | [简体中文](README.md)

Open **Tasks** from the home screen to import video, audio, or images. Use a node graph or Quick configuration to save a workflow for each source. Run the batch in the queue to produce one or more output files per source.

The `qt-ui-port` branch uses Qt 6 Widgets and C++20 with the C++17 backend through a C ABI. The Flutter application lives on `main` and the native Android application on `mobile_UI`. See the [Qt feature matrix](qt_app/docs/parity-matrix.md) for current capabilities and execution limits.

## Workspace and navigation

- **Home** — Choose **Tasks** to import and process media or **Presets** to open Configurations. Select a project under **Recent files** or choose **Open…** to browse for a JSON graph. The About menu includes version information and acknowledgments.
- **Home search** — Click the search field in the title bar or press `Ctrl+K`. Type a partial name or keyword, use `/settings node` to find settings, or use `/recent intro` to search recent files. Type `/` to list commands. Press `Tab` to complete, use the arrow keys to navigate, and press Enter to open the file or settings panel. Press `Esc` to dismiss.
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

The executor rejects multi-source containers, logic gates and blocks, control connections, plugin nodes, and unsupported nodes or parameters. Editing, saving, validating, probing ports, and previewing paths do not start media processing.

## Editing and recovery

The node editor opens in a separate window with multiple tabs. Press Ctrl+Home to cycle through the sources in the current tab without changing zoom. Open the node library or properties panel from View to dock, float, or close it. A single click previews a library item. A double click or drag adds it to the canvas. The canvas supports copy, paste, undo, redo, select all, and delete. Text inputs retain their own editing shortcuts.

Save standalone graphs as JSON or exchange FPPX files with optional AES-128/256 encryption through the shared backend. Reopening the same document lets you recover a separate automatic draft. Use the Configurations page to manage templates without source paths, open recent documents, or import FPPX files. Select a template and press F2 to rename it in place. AI and MCP are optional. Local editing and processing work offline.

## Plugins and sources

Turn on **Enable plugins** in Settings and open **View → Plugins** in the workspace. Use **Installed plugins** to search your local collection or import a `.fppplugin` file. New installations are disabled by default. Review permissions before enabling a plugin. Validated plugin nodes are available in the editor once enabled. The queue cannot execute them yet.

Open **View → Plugin marketplace**. Click **Sources (S)** in the title bar or press S to select one or more sources, then choose **Load plugins** to fetch their indexes. You can add a GitHub repository or a `repo.json` file served over HTTPS. Right-click a custom source to edit or remove it. The default source cannot be removed. Search the marketplace by plugin, author, or tag. The marketplace checks the installed version and host and API compatibility before downloading. See the [plugin API](qt_app/plugins/API.md).

The small tag in the upper right corner of each marketplace card shows the required host version.

## Monet colors

Open **Settings → General → Interface → Monet color source** and select **Custom two-tone**. Click the primary or secondary color and use the picker or enter a six-digit hex code. Preview the change, then click **OK** to save or press Esc to cancel. The primary color highlights buttons and focus. The secondary color highlights selected rows and accents.

You can also choose System accent, Ocean blue, Jade, Violet or Amber. By default the app reads the accent Qt supplies at startup and falls back to Ocean blue if unavailable. Restart the app after changing your system accent. Light mode uses a white background. Dark mode defaults to dark gray and exposes a **Pure black background** switch. The node canvas has a separate background setting.

Menus, search results, settings, media cards and editor panels update together. In an open drop-down, a check mark stays on the current value while you hover over other options. Click an option to apply it.

Import and enable the [sample theme pack](plugin_sdk/examples/material-theme/manifest.json), then open **Settings → General → Plugin themes** or the plugin details to preview and apply a palette. You can switch back to **Plugin palette** even after disabling the plugin. **Reset colors** clears the custom pair and saved plugin colors and restores the system accent, keeping the interface and canvas modes.

## Local builds

Install CMake 3.21+, Ninja, a C++20 compiler, Qt 6.8+ with Core, Gui, Widgets, Svg, Test, Concurrent, and Network, and the zlib development package. Linux also needs Qt DBus and OpenGL/XKB development libraries. Tests require Python 3, Node.js, Clang with wasm32 support, and `wasm-ld`. Put FFmpeg and ffprobe on `PATH` for media probing and tests.

Run the [desktop build script](build/build_desktop.sh) from the repository root on the target operating system. It detects Linux, Windows, or macOS, builds Release with the WASM interpreter enabled by default, runs CTest, installs into the chosen directory, and checks backend connectivity and application startup. On Windows, use Git Bash with MSVC configured. See the [desktop build guide](build/README.md) for platform dependencies and packaging instructions.

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" bash build/build_desktop.sh
```

On Linux, run `artifacts/qt-stage/bin/ffmpegpp_qt`. On Windows, run `ffmpegpp_qt.exe` in the same directory. On macOS, open `artifacts/qt-stage/FFmpeg++.app`. Keep the full installation directory or application bundle together. The application locates its backend and Qt plugins relative to the installation. Use `FFMPEGPP_LIB` to override the backend library for development.

### Debugging and testing on Linux

This Debug build enables the backend and disables the WASM interpreter. To enable the interpreter, use a new build directory with `-DFFMPEGPP_ENABLE_PLUGINS=ON`. Plugin use still requires enabling plugins in the UI and validating the installation directory.

```sh
cmake -S . -B .qt-build/debug -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DFFMPEGPP_BUILD_BACKEND=ON -DFFMPEGPP_ENABLE_PLUGINS=OFF
cmake --build .qt-build/debug --parallel 2
ctest --test-dir .qt-build/debug --output-on-failure --no-tests=error
.qt-build/debug/qt_app/ffmpegpp_qt
```

CTest uses offscreen rendering. With the commands above, regression screenshots default to `.qt-build/debug/artifacts/qt/`. Set `FFMPEGPP_RESUME_ARTIFACTS` and `FFMPEGPP_T3_ARTIFACTS` at configuration time to override the integration and window test output directories. See [qt_app/tests](qt_app/tests/CMakeLists.txt) for standalone window tests.

## GitHub Actions and packages

Run these workflows manually from Actions. Select the `qt-ui-port` branch.

| Workflow | Purpose |
| --- | --- |
| [Quality Gate](.github/workflows/quality.yml) | Build and test Debug on Ubuntu 22.04 and 24.04 with plugins both enabled and disabled. |
| [Desktop Build (Manual)](.github/workflows/debug-build.yml) | Select Windows x64, Linux x64, Linux ARM64, or macOS. Builds Release by default and keeps the portable bundle plus an EXE, DEB, or DMG installer for seven days. |
| [Build & Release](.github/workflows/build-release.yml) | Check the `qt-<version>` tag, build installers for all four targets, and create a draft release. An existing release or draft with the same tag stops the workflow. |

Validate each package on its target OS. Linux checks the extracted DEB. Windows and macOS run startup checks with the bundled Windows and Cocoa platform plugins respectively. The macOS app uses ad hoc signing. Distribution signing and notarization are separate steps.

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
