# FFmpeg++ · Qt Desktop Node Editor

This branch implements a desktop node editor with Qt 6 Widgets and C++20. It uses the same C ABI, C++17 backend, plugin SDK, and protocol documentation as `main`. The Flutter application remains on `main`.

English | [简体中文](README.md)

## Current scope

The Qt application provides the graph canvas, node library, property panels, undo/redo commands, logic gates and blocks, JSON documents, FPPX import/export, automatic drafts, media probing, and validation of an existing local plugin installation. See the [editor parity matrix](qt_app/docs/parity-matrix.md) and [backend client API](qt_app/backend/API.md).

Import local media in Projects, save a workflow for each source, and add it to the queue. Start all waiting tasks or filter the list and choose Start selected. Select a completed task to open its media file or output folder. Execution supports single-source jobs with one or more outputs. Containers, logic blocks, plugin steps and pausing whole jobs remain unsupported.

The workspace has File, Edit, View and Help menus. Use the gear next to the window controls to open Settings. Choose Back or press Esc to return to the workspace or editor.

The existing [product manual](docs/index.md) also describes Flutter features. Use the parity matrix to determine which editor behavior is available in Qt.

## Build and run

Install CMake 3.21+, Ninja, a C++20 compiler, and Qt 6.8+ with Core, Gui, Widgets, Test, Network, Concurrent and the zlib development package. Linux also needs Qt DBus and OpenGL/XKB development libraries. Default regression builds require Python 3, Node.js, a Clang toolchain with wasm32 support, and `wasm-ld`, even when the embedded plugin interpreter is disabled. Install `clang` and `lld` on Linux; use Homebrew LLVM on macOS. Put FFmpeg and ffprobe on PATH for media probing and real media regressions.

```sh
cmake -S . -B .qt-build/debug -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DFFMPEGPP_BUILD_BACKEND=ON -DFFMPEGPP_ENABLE_PLUGINS=OFF
cmake --build .qt-build/debug --parallel 2
ctest --test-dir .qt-build/debug --output-on-failure --no-tests=error
.qt-build/debug/qt_app/ffmpegpp_qt
```

Use `QT_QPA_PLATFORM=offscreen` without a display. Regression screenshots default to `artifacts/qt` inside the build directory. Set `FFMPEGPP_RESUME_ARTIFACTS` and `FFMPEGPP_T3_ARTIFACTS` at configuration time to override integration and shell evidence directories. Backend regressions default to the `BUILD_TESTING` setting and can be controlled separately with `FFMPEGPP_BUILD_TESTS`.

To build the bounded WASM interpreter, use a separate build directory with `-DFFMPEGPP_ENABLE_PLUGINS=ON`. Plugin use in the editor remains opt-in and requires an existing validated installation directory; saved display metadata does not authorize plugin execution.

## Install and package

```sh
cmake --install .qt-build/debug --prefix "$PWD/qt-stage"
QT_QPA_PLATFORM=offscreen qt-stage/bin/ffmpegpp_qt --backend-check
```

See the [desktop build and packaging guide](build/README.md) for the root CMake entry point, Linux `.deb`, Windows installer, and macOS application packaging. The application locates the backend relative to its installation; `FFMPEGPP_LIB` provides an explicit development override. Windows, Linux ARM64, and macOS packages require validation on their target runners.

The Qt workflows build the Qt application and native library without Flutter. Historical Android scripts and payment-model tools belong to the Flutter implementation and are not used by these workflows.

## Editing workflow

Create or open a graph, add nodes from the node library, connect compatible ports, edit properties, and save JSON or exchange FPPX files. The node library and property docks start collapsed and can be opened from the View menu. A single click previews a library item; a double click or drag adds it. Canvas shortcuts support selection, copy/paste, delete, undo, and redo while text inputs retain their own editing shortcuts.

FPPX encoding and optional AES-128/256 encryption use the shared backend. Drafts are separate from explicit saves. Media containers, logic blocks, and design probes describe and inspect graph structure; they do not provide a Qt task runner.

| Directory | Purpose |
| --- | --- |
| [qt_app](qt_app/) | Qt desktop application and regression sources |
| [server_cpp](server_cpp/CMakeLists.txt) | Shared native C ABI, FPPX, media operations, and plugin runtime |
| [plugin_sdk](plugin_sdk/README.md) | Shared plugin schemas, examples, and build tools |
| [docs](docs/index.md) | Product documentation and protocol references |

The project uses the custom [MITNC-1.0 source-available license](LICENSE), which is not OSI-approved and excludes Anthropic and its affiliates/systems. Qt, FFmpeg, and other dependencies retain their own licenses and distribution requirements.
