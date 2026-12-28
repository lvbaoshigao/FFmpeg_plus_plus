# FFmpeg++

<div align="center">

**Android-first audio, video, and image processing with visual node workflows**

[![Platform](https://img.shields.io/badge/platform-Android%20arm64-blue?logo=android)](docs/build/android.md)
[![Kotlin](https://img.shields.io/badge/Kotlin-2.3.10-7F52FF?logo=kotlin)](https://kotlinlang.org/)
[![Jetpack Compose](https://img.shields.io/badge/Jetpack%20Compose-Material%203-4285F4?logo=jetpackcompose)](https://developer.android.com/jetpack/compose)
[![C++](https://img.shields.io/badge/C++-17-00599C?logo=cplusplus)](https://isocpp.org)
[![FFmpeg](https://img.shields.io/badge/FFmpeg-8.0-007808?logo=ffmpeg)](https://ffmpeg.org)
[![License](https://img.shields.io/badge/license-MITNC--1.1-custom)](LICENSE)

English | [简体中文](README.md)

> **Development approach:** Most code is developed with AI assistance; project direction, design decisions, and acceptance remain under human oversight.

</div>

> **mobile_UI branch:** This checkout is the Android/Kotlin implementation. Start at android/ and use the Android build guide. The main branch retains cross-platform and desktop documentation; its build instructions do not define this branch.

---

## Overview

**FFmpeg++** is an Android video, image, and audio processing application with a
**node editor**. The visual workflow remains compatible with the project documentation and FPPX formats. Create and connect `Start → Process → Output` nodes on an infinite canvas;
the application validates the graph and generates the corresponding `ffmpeg` calls.

The interface uses **Kotlin**, Jetpack Compose, and Material 3. A **C++17** native backend is
connected through JNI. **FFmpeg** performs media processing, while **ffprobe** provides media
information; the three arm64 native files are bundled in the APK.

The experimental plugin system can package C/C++ node logic as constrained WebAssembly modules; the host validates and schedules their supported media operations. See the [plugin developer guide](docs/plugins/index.md).

### Use cases

- **Parameter configuration**: configure filters, encoders, stream mapping, and subtitle burn-in
  through nodes and parameter panels.
- **Batch processing**: reuse the same processing chain across multiple files.
- **Workflow inspection**: review processing relationships in the graph and inspect generated commands.

Node graphs can be inspected, saved, reused, and shared.

### Processing modes

| Mode | Intended use |
|------|----------|
| **Node Editor** | Define multi-step processing relationships for transcoding, filters, subtitles, and audio in one graph |
| **Quick Config** | Configure preset parameters for a single file and submit the task to the queue |

---

## Interface

### Projects and navigation

Add files on the Projects page and open a card to edit its workflow. Applying a preset updates that file. Queue the file and start processing when ready.

- **Settings → Navigation layout → Navigation items** controls which shortcuts appear on phones and on the side rail. Projects and Settings stay visible. Queue, Presets and enabled Plugins are optional.
- **Settings → Theme and cards** offers **Liquid glass** and **Monet**. Both support system, light and dark modes. The default background is white in light mode and dark gray in dark mode. The **Pure black background** switch appears only in dark mode. Switching themes preserves custom colors and glass settings.
- In Monet, choose **Monet colors → Custom pair**. Tap each color to select a swatch, adjust the hue, saturation and value sliders, or enter a six-digit hex code. The primary color highlights buttons and focus. The secondary color highlights selected menu items and navigation tabs. You can also choose the built-in palette or a single custom color with an optional gradient. Android 12 and later default to dynamic color unless you already chose a palette.
- Tap a label or its value to open a menu next to the field on the right. Monet marks the current value with a rounded highlight and a check mark. A ripple spreads from your touch within each card’s rounded corners. The card springs back on release.
- Both themes have a floating bottom bar. Drag across it and release to switch pages. A colored highlight follows your finger in Monet. In Liquid glass, a lens stretches as you drag and springs back when you release. Try it in the glass theme preview or disable animations under **Settings → Motion**.
- **Liquid glass** styles header actions, cards, fields, dialogs, switches and sliders. Cards can also use a frosted or solid finish. Hardware-accelerated Android 13+ supports refraction. Android 12 supports blur. Older devices and software rendering use translucent surfaces and highlights.
- In Liquid glass, the top-right actions share a single capsule. The More menu expands from its icon. In Projects, Presets and Logs, tap the magnifier to expand the search field across the header. The close button separates from the end of the field.
- In Presets, switch between Graphs and Quick. Tap Search to filter the list or a preset name to preview it. Edit, Apply and More sit together and move below the name when larger text needs the space.
- When Queue is hidden, start processing from the Projects menu. Once processing starts, tap the progress ring for a read-only summary. Restore Queue for task controls. [Notification behavior](docs/build/android-notifications.md) depends on the device and vendor permissions, including Xiaomi HyperOS.
- **Queue** shows CPU use, memory in use and GPU use. Tap the readings for details. If system counters are restricted, **App CPU** indicates app-only usage. A dash means the device did not report a value.
- **Settings → Keyboard shortcuts → Customize shortcuts** groups hardware keyboard actions by page. Ctrl+F searches Projects or Presets, and Ctrl+3 opens Presets. In Queue, Ctrl+Shift+P pauses or resumes tasks and Ctrl+M toggles the system monitor. In the node editor, Ctrl+0 fits the graph to the screen and Ctrl+L arranges nodes.

### Plugin themes

Tap **Details** on a marketplace card to see its full version, tags and compatibility. The [Material Studio example](plugin_sdk/examples/material-theme/manifest.json) provides a light Jade palette and a dark Dusk palette. Enable the plugin, open **Manage plugin → Themes and wallpapers** and select a palette. Review colors and typography before tapping **Apply**.

### Node Editor

<img src="make/2.png" alt="FFmpeg++ node editor" width="100%">

Connect nodes by their ports on the canvas. Select a node and open **Properties** to edit its parameters. The application validates the graph before executing the generated FFmpeg calls.

Tap the rotation icon to switch between **Landscape editor** and **Follow system rotation**. In landscape, wider windows show the node list, properties or preview beside the canvas. You can still pan and zoom while a panel is open. Leaving the editor restores the previous orientation.

---

## Node editor workflow

The basic workflow is **create nodes → connect nodes → execute the task**.

Drop an ungrouped processing node inside an expanded logic block to add it. One undo restores both the position and the previous membership. Audio previews and exports use the same clip range, including in presets from earlier Qt releases.

### Step 1 — Place nodes

Add processing nodes through the toolbar or context menu. Every pipeline starts with a **Start**
node and ends with an **Output** node; processing nodes go in between:

- **Transcode & filters**: video transcode (codec / bitrate / CRF / resolution / frame rate), video
  filters (brightness, contrast, saturation, gamma, hue, vignette, denoise, sharpen, grayscale),
  geometry (scale / flip / rotate), overlay (watermark / logo with 5-position placement, opacity,
  scale and margin).
- **Audio**: transcode, speed, volume, dynamic compression, fade in/out, metadata, audio extraction,
  reverse, and a three-band equalizer.
- **Image**: format conversion, crop, rotate, scale, brightness, adjust (saturation · gamma ·
  contrast), noise, sharpen, denoise, channel extraction.
- **Pacing & trimming**: speed change, time-range clipping, single-frame / range / full frame
  extraction, interactive video crop.
- **Combining**: concatenating multiple files, turning an image sequence into video, subtitle burn-in
  (SRT / ASS / SSA with a color picker and font selector).
- **Media Compression** (General): compress video, audio, and images with Light / Balanced / Strong
  levels while keeping the current input format and extension. Adopt the result only when it is smaller;
  otherwise retain the original bytes. Strong compression may reduce visual or audio quality; savings depend on the source.

The **Audio Spectrum / Audio Waveform** nodes generate a single PNG, JPG, or WebP image with
configurable dimensions. Their image outputs can continue through image processing nodes.
**Video Reverse** reverses the source audio alongside the picture; **Video Fade** can place
fade-out automatically from the current input duration. Reverse buffers media, so trim long files first.

Select a media category before filtering the node list, then sort by English name (A–Z) or usage.
Successful node additions update local usage counts. Reset them in Settings → Node usage;
favorites are preserved.

### Step 2 — Connect them into a graph

Connect an output port to the next node’s input port. The editor checks graph validity and
constructs the execution plan:

- cycle detection, connection type conflicts, dangling nodes, missing Start / Output nodes;
- duration constraints (for example when a clip duration is incompatible with a downstream node);
- compatible adjacent nodes can be combined into a **single ffmpeg command** to reduce repeated encoding.

**Logic blocks and logic gates** provide repetition and conditional execution. Loop blocks repeat
a sub-chain by count or condition. AND / OR / NOT / NAND / NOR / XOR / XNOR gates, constant 1 / 0,
and a time trigger participate in enable/status connections that control whether a processing node runs.

### Step 3 — Run and reuse

Each **source node** corresponds to an independent task, allowing one graph to be applied to
multiple files. The processing queue displays progress, processing speed, and estimated remaining time.

Save a validated graph to the **Config Library**, or export it as a `.fppx` configuration file for exchange.
Import checks compatibility with the application version and media type; successful execution must
still be verified with the intended media.

---

## Additional features

### AI Assistant

The built-in AI chat panel accepts natural-language requests, such as compressing a video and
adding a watermark. The configured model can generate or modify nodes and parameters on the canvas.
Tool results drive multi-round checks and repairs; user questions wait for an answer before continuing.
Complex edits can use validated batches with local node references and a single undo step. Planning quality still depends on the configured model and its tool-calling capabilities.

Both the **OpenAI** and **Anthropic** protocols are supported, with multiple model profiles and
multi-API-key rotation. Keys are encrypted locally.

### MCP Server (Model Context Protocol)

FFmpeg++ includes an MCP HTTP server (**off by default**) that exposes the following interfaces
to compatible AI clients and automation workflows:

- **Endpoint**: `http://127.0.0.1:<port>/`, JSON-RPC 2.0 over HTTP POST, with batch requests and
  protocol version negotiation;
- **Tools (27)**: canvas operations (`add_node` / `connect_nodes` / `modify_node_params` / `undo` /
  `save` / `rename_node` …), reads (`list_nodes` / `list_connections` / `get_graph_stats` /
  `error_check`), media and files (`probe_video` / `list_directory` / `read_file_info`), tasks
  (`list_tasks` / `get_task_info` / `cancel_tasks`), logic gates (`add_gate` / `set_gate_params`),
  containers (`list_containers` / `get_container_pipeline`) and more;
- **Resources (3)**: `pipeline://current`, `videos://loaded`, `tasks://all`;
- **Permission switches**: Allow Write (off by default — every mutating tool is rejected while off)
  and Allow File Access (on by default; gates directory listing, file info, media probing and log
  reading);
- **Security**: binds `127.0.0.1` only by default; switching to `0.0.0.0` exposes it on the LAN and
  then enforces an access token (`x-mcp-token` header or `Authorization: Bearer <token>`, shown in
  Settings).

> Clients that use stdio transport can connect through an HTTP ↔ stdio bridge such as `mcp-proxy`.

### Android

The mobile_UI implementation is a Kotlin/Jetpack Compose Android application targeting arm64-v8a and Android 8.0+:

- the adaptive workspace uses a bottom navigation dock on phones and a side rail on wider windows;
- Liquid glass, Monet, dynamic color, predictive back, and high-refresh-rate requests are handled in Kotlin.
- ffmpeg / ffprobe are bundled as Android-native executables, together with libffmpegpp.so; no external desktop runtime is required;
- H.264 / HEVC MediaCodec encoding options are built into the native FFmpeg artifact; actual support depends on the device and parameters.

### Interface and runtime management

- **Interface**: dark / light themes, accent colors, background images, multiple surface styles
  (liquid glass / blur / solid), fonts and text scale, customizable keyboard shortcuts, Chinese and
  English UI;
- **Bundled media runtime**: Android ships the native FFmpeg, ffprobe, and C++ backend files inside the arm64 APK;
- **Editing experience**: canvas auto-layout, undo / redo, autosave, and a debug overlay showing the
  execution plan;
- **Processing queue**: sequential batch execution, persisted results, per-task cancel and stop-all;
- **App updates**: built-in update check, download and install (SHA-256 verified).
- **Detailed diagnostics**: enable **Settings → Advanced → Debug → Very verbose logs** (off by default). The preference takes effect immediately and persists. Use the **Trace** filter in Logs for operation IDs, elapsed times, counts and failure types across startup, storage, media probing, tasks, pipeline steps, processes, previews, AI and MCP; ordinary Debug Mode is independent. To save these entries, also enable **Save Logs** and choose a directory (10 MiB per file, one rotated backup; the UI retains the latest 2000 entries). New trace events contain fixed labels and statistics, without request bodies, commands, file paths or credentials. MCP log reads exclude trace entries.

---

## Download and installation

This branch provides Android arm64-v8a APKs. Use the [GitHub Releases page](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) and choose an app-release.apk asset when one is published. A locally built debug APK is for development and testing, not a formal release.

| Platform | Architecture | Package |
|----------|--------------|---------|
| Android | arm64-v8a, Android 8.0+ | app-release.apk |

The APK bundles the native media tools. Device support for MediaCodec, notifications, and vendor surfaces still needs real-device verification. For Windows, Linux, and macOS product documentation, use the cross-platform documents on the main branch.

---

## Star history

<a href="https://star-history.com/#lvbaoshigao/FFmpeg_plus_plus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date" />
  </picture>
</a>

---

## Building from source

This mobile_UI checkout is Android/Kotlin first. The source build is deliberately split into a Linux x86_64 native stage and an Android Gradle packaging stage.

### Architecture

~~~text
Kotlin 2.3.10 + Jetpack Compose / Material 3
        │ JNI transport
        ▼
C++17 backend with plugin runtime
        │ nativeLibraryDir
        ├── libffmpegpp.so
        ├── libffmpeg.so     (Android PIE executable)
        └── libffprobe.so    (Android PIE executable)
~~~

### Prerequisites

- Linux x86_64 host for the native cross-build
- JDK 17 or newer (CI uses JDK 21)
- Android SDK platform 36, build-tools 35.0.0, platform-tools
- Android NDK 28.2.13676358
- CMake, Make, pkg-config, Python 3, curl, tar, gzip, bzip2, xz, unzip, and binutils

The project uses Gradle Wrapper 8.14.3, Android Gradle Plugin 8.13.2, Kotlin/Compose plugins 2.3.10, Java/Kotlin JVM target 17, compileSdk/targetSdk 36, minSdk 26, and ABI arm64-v8a. The app version is currently 6.0.0-beta3 with version code 3.

### Build steps

Check out `mobile_UI` and run the following commands from the repository root.

~~~sh
# 1. Build FFmpeg, ffprobe, and the C++ JNI backend
JOBS=2 bash build/android/build_ffmpeg.sh

# 2. Package a release APK
bash build/android/build_apk.sh release
~~~

For a debug APK use bash build/android/build_apk.sh debug. The convenience entry point bash build/build_all.sh android performs both stages; all is an Android-only alias in this branch and does not build desktop targets.

The native stage places libffmpegpp.so, libffmpeg.so, and libffprobe.so under FFMPEGPP_CACHE/dist/. The packaging stage copies them into android/app/src/main/jniLibs/arm64-v8a/ and runs :app:assembleRelease or :app:assembleDebug.

Release builds use R8 to shrink code and resources. For both variants, the packaging script checks the JNI bridge name, notification icon, plugin SDK, license notices and all three native files inside the APK. It reports the APK size and the combined size of the packaged DEX files.

### Verification commands

These commands are verification procedures, not pre-recorded results:

~~~sh
cd android
./gradlew :app:testDebugUnitTest
./gradlew :app:lintDebug
cd ..
bash tool/verify_android_notifications.sh --jvm
~~~

The C++ host test path used by CI is:

~~~sh
cmake -S server_cpp -B android/build/host -G Ninja \
  -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_HOST_JNI=ON
cmake --build android/build/host --parallel 2
ctest --test-dir android/build/host --output-on-failure
cd android
./gradlew -PnativeHostDir="$PWD/build/host" \
  :app:testDebugUnitTest :app:lintDebug
~~~

On an arm64 device:

~~~sh
adb devices
adb install -r android/app/build/outputs/apk/release/app-release.apk
~~~

A successful command or APK installation does not replace testing media processing, background execution, notifications, and vendor-specific surfaces on a real device.

### Build outputs and signing

| Variant | Output |
|---------|--------|
| Debug | android/app/build/outputs/apk/debug/app-debug.apk |
| Release | android/app/build/outputs/apk/release/app-release.apk |

For local signing, copy android/key.properties.example to android/key.properties and fill the four keystore fields. Without that file, the local release task falls back to the debug key and prints a warning; do not distribute that artifact as a formal release. CI release signing requires the repository secrets documented in build/README.md.

### Repository layout

~~~text
FFmpeg_plus_plus/
├── android/       # Kotlin/Compose application, JNI bridge, tests, and native jniLibs
├── server_cpp/    # C++17 backend, media calls, FPPX codec, and plugin runtime
├── plugin_sdk/    # Plugin headers, schemas, examples, and tools
├── build/         # Android native and APK build scripts
├── docs/          # Product, format, plugin, and build documentation
└── .github/       # Manual Android quality and packaging workflows
~~~

### Technology stack

| Layer | Technology |
|-------|------------|
| UI framework | Kotlin 2.3.10 · Jetpack Compose · Material 3 |
| Native bridge | JNI transport to the C++17 backend |
| Processing engine | FFmpeg 8.0 / ffprobe (Android-native executables) |
| Async/runtime | Kotlin coroutines and Android foreground service |
| Tests | JUnit, Robolectric, Compose UI tests, C++/CTest checks |
| Packaging | Gradle Wrapper · Android Gradle Plugin 8.13.2 |
| CI/CD | GitHub Actions — manual Android debug, release, quality, and documentation workflows |

For Windows, Linux, and macOS cross-platform build instructions, use the main branch documentation. Do not use removed legacy UI directories, package-manager commands, or legacy APK output paths in this branch.

</details>

---

<div align="center">

<sub>Kotlin · Jetpack Compose · C++17 · FFmpeg · Code developed with AI assistance and human design and review</sub>

The original project code and SDK use the source-available [MIT + No Capture 1.1 license](LICENSE) (`LicenseRef-MITNC-1.1`). See Section 2 for exclusions and exceptions.

This branch does not bundle the Flutter Tabler SVG collection. See [third-party notices](THIRD_PARTY_NOTICES.md) for separately licensed components and attribution.

To read the bundled licenses offline, open Settings → About FFmpeg++ → Credits and licenses → Licenses and notices.

</div>
