# FFmpeg++ · Qt Desktop Workspace

English | [简体中文](README.md)

Import video, audio, or images in Projects, edit a node graph or a quick configuration, then run your jobs in the queue. Each source has a separate workflow and can produce multiple output files.

The `qt-ui-port` branch uses Qt 6 Widgets and C++20 with the C++17 backend through a C ABI. The Flutter application lives on `main` and the native Android application on `mobile_UI`. See the [Qt feature matrix](qt_app/docs/parity-matrix.md) for current capabilities and execution limits.

## Workspace and navigation

- **Custom title bar** — Use File to add media, open a configuration, or import FPPX. Edit offers project search, View switches pages, and Help opens update checks. Drag an empty area of the title bar to move the window or double-click to maximize or restore it.
- **Settings** — In both the workspace and the node editor, the top-right controls are Minimize, Maximize or Restore, Close, and Settings. Click the gear to open a separate window with searchable settings for appearance, shortcuts, drafts, and the runtime environment. Select Back or press `Esc` to return to the original window.
- **Settings in small windows** — AI, chat, MCP, and extension settings use the page scrollbar. Switching categories takes you to the top. The extension source selector sits above its action buttons.
- **Sidebar** — Switch between Projects, Node editor, Queue, Configurations, and logs. Narrow windows automatically switch to icons. The button at the bottom of the sidebar and the View menu let you expand or collapse navigation. The app remembers your manual choice.

## From source to output

1. In Projects, select **Add files** or drop local media into the window. Select a source after probing to edit its workflow.
2. Connect the source, processing nodes, and outputs in the node editor. For linear workflows, edit the steps in Quick configuration and select **Apply to current graph**. You can undo this step or save the configuration separately.
3. Select **Validate flow**, check parameters and output paths, then choose **Add to queue**. For a batch, save each source’s workflow and select **Add all to queue** in Projects. Review the number of added tasks and reasons for any skipped sources.
4. In Queue, select **Start all** or filter the list, select waiting jobs, and choose **Start selected**. Start selected only runs visible, eligible jobs in your selection. You can also cancel, retry, or remove selected jobs. Select a completed job to open the media file or its output folder. After a normal exit, start any remaining waiting jobs manually.

**Stop all** cancels waiting jobs and requests cancellation of running jobs. Whole-job pause and resume are unavailable. The executor rejects multi-source containers, logic gates and blocks, control connections, plugin steps, and unsupported parameters. Editing, saving, and validating a workflow leave media processing idle.

## Editing and recovery

The node editor opens in a separate window with multiple tabs. Open the node library or properties panel from View to dock, float, or close it. A single click previews a library item. A double click or drag adds it to the canvas. The canvas supports copy, paste, undo, redo, select all, and delete. Text inputs retain their own editing shortcuts.

Save standalone graphs as JSON or exchange FPPX files with optional AES-128/256 encryption through the shared backend. Reopening the same document lets you recover a separate automatic draft. Use the Configurations page to manage templates without source paths, open recent documents, or import FPPX files. AI and MCP are optional. Local editing and processing work offline.

## Local builds

Install CMake 3.21+, Ninja, a C++20 compiler, Qt 6.8+ with Core, Gui, Widgets, Test, Concurrent, and Network, and the zlib development package. Linux also needs Qt DBus and OpenGL/XKB development libraries. Tests require Python 3, Node.js, Clang with wasm32 support, and `wasm-ld`. Put FFmpeg and ffprobe on `PATH` for media probing and tests.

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

This branch does not bundle the Flutter Tabler SVG collection. See [third-party notices](THIRD_PARTY_NOTICES.md) for separately licensed components and attribution.
