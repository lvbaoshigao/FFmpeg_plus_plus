# 从源码构建：先准备什么

本章面向希望在本机运行或修改 FFmpeg++ 的开发者。完成准备后，选择与你的操作系统相符的平台教程，依次得到可运行的应用、检查原生后端，再准备实际处理媒体所需的 FFmpeg。

本文以当前工作区的 **6.0.0-beta3+2** 为准。最低 SDK 约束是 **Dart `^3.13.0`、Flutter `>=3.47.0`**；发布工作流固定 **Flutter 3.50.0**，复现发布环境时优先使用这个版本及其随附的 Dart。最低版本约束与 CI 固定版本承担不同作用，不要只升级系统中单独安装的 Dart。

## 先理解要构建的三部分

| 部分 | 如何得到 | 负责什么 |
| --- | --- | --- |
| Flutter 应用 | Flutter 按目标平台构建 | 界面、项目、配置、任务调度与平台集成 |
| C++17 原生后端 | CMake 编译为 `ffmpegpp.dll`、`libffmpegpp.so` 或 `libffmpegpp.dylib` | 经 Dart FFI 提供媒体处理与插件宿主接口 |
| FFmpeg 与 ffprobe | 桌面另外安装或随应用准备；Android 用交叉编译脚本生成 | 执行转码、分析媒体与生成预览 |

原生后端主要通过子进程调用 FFmpeg 工具，普通桌面后端构建不要求先安装 FFmpeg 的 C/C++ 开发头文件。只有 FFmpeg 可执行文件而没有 FFmpeg++ 后端库，界面也不能完整工作。

Linux 的 Flutter CMake 工程会一起构建和打包后端。Windows、macOS 先单独编译后端，再放入应用运行目录。Android 的 Gradle 工程打包预先生成的 arm64 原生文件；直接执行 Flutter APK 构建不会替你交叉编译这些文件。

本章提供 Windows x64、Linux x64 / ARM64、macOS、Android arm64 的实际构建入口。仓库中存在其他 Flutter 平台目录，并不代表 Web 或 iOS 已有可交付的原生后端与发布流程；请按本章列出的平台选择目标。

## 1. 获取完整仓库

在准备存放源码的目录打开终端：

```sh
git clone https://github.com/lvbaoshigao/FFmpeg_plus_plus.git
cd FFmpeg_plus_plus
git status --short
```

正常新克隆的工作区应没有修改。后文除非明确写出 `cd ffmpegpp_gui`，都从这个仓库根目录开始。Windows 教程使用 PowerShell，其他教程使用 Bash。

当前仓库没有默认的 Git 子模块初始化要求。Flutter 的若干包已随仓库放在 GUI 的 `third_party` 目录，并通过本地 path 依赖引用；要保留完整仓库结构，不能仅下载界面的 `lib` 目录。首次解析的其他 pub 包、WAMR 源码和 Android 工具源码仍可能需要联网或事先准备缓存。

## 2. 检查基础工具

安装 Git 和 Flutter SDK，将 Flutter 的 `bin` 目录加入 PATH，然后检查：

```sh
flutter --version
flutter doctor -v
cmake --version
```

确认 Flutter 输出包含满足约束的 Dart，CMake 至少为 **3.20**。后端同时编译 C 和 C++，需要 C 编译器及支持 **C++17** 的 C++ 编译器。各平台还需要以下工具：

| 构建目标 | 宿主与工具要求 |
| --- | --- |
| Windows x64 | Windows、Visual Studio 的“使用 C++ 的桌面开发”组件、MSVC x64、Windows SDK、CMake；本文使用 PowerShell 7，默认后端生成器为 NMake |
| Linux x64 / ARM64 | 对应架构的 Linux、Clang / GCC、CMake、Ninja、pkg-config、GTK3 与桌面插件依赖、Python 3；可选 deb 打包需要 dpkg-deb |
| macOS | macOS、完整 Xcode 及命令行工具、CMake；插件由当前工程的 Swift Package Manager 集成 |
| Android arm64 | Linux x86_64、Flutter、Android SDK 与命令行工具、两个指定版本的 NDK、JDK、Python 3、Make、CMake、pkg-config 及解包下载工具 |

Ninja 是 Linux Flutter 构建工具链的一部分；Windows 后端默认使用 NMake，Android 原生依赖脚本使用 Make。它们不是可以随意互换的同一个工具。各平台需要安装的具体包见对应教程。

先修复 `flutter doctor -v` 中与你的目标平台相关的问题；例如只做 Linux 桌面开发时，不必为了 Android 警告先配置 NDK。

## 3. 解析 Flutter 依赖

```sh
cd ffmpegpp_gui
flutter pub get
cd ..
```

命令成功后会生成包配置，供 Flutter 与 Android 补丁脚本使用。后续手动构建命令使用 `--no-pub`，表示复用这次成功解析的依赖；修改依赖约束后要重新运行 `flutter pub get`。平台一键脚本自身也会先解析依赖，无需每次重复执行上述步骤。

## WASM 插件宿主是否需要额外安装

标准后端默认开启 `FFMPEGPP_ENABLE_PLUGINS=ON`，把 **WAMR 2.4.6** 的解释器静态编入 FFmpeg++ 后端库。第一次 CMake 配置会下载固定提交的源码并校验 SHA-256，随后在私有构建目录应用仓库要求的补丁。运行应用不需要另装 `iwasm`，也没有需要另外打包的 WAMR 动态库。

构建插件宿主本身使用 C/C++ 工具链，不要求先安装 WASI SDK。只有要把自己的插件编译为 WASM 时，才需要按[插件 SDK 教程](../plugins/sdk.md)准备相应工具。

直接配置 CMake 后端时可用：

| CMake 参数 | 用途与限制 |
| --- | --- |
| `-DFFMPEGPP_ENABLE_PLUGINS=ON` | 标准构建，保留 WASM 节点执行能力，默认开启 |
| `-DFFMPEGPP_WAMR_SOURCE_DIR=/absolute/path/to/wasm-micro-runtime` | 使用预先准备的离线源码；必须与运行时配置固定的提交及补丁片段匹配，不能随意换版本 |
| `-DFFMPEGPP_ENABLE_PLUGINS=OFF` | 仅适合明确不需要 WASM 的专项后端构建；不能执行 WASM 节点，当前 APK 脚本会拒绝这种后端 |

这些是传给**实际后端 CMake 配置命令**的参数，不是任意 Flutter 命令都支持的选项。Android 原生脚本显式开启插件宿主；界面的实验功能开关也不能替后端补装运行时。

## 选择平台并验证结果

| 目标 | 接下来执行 | 成功后的主要产物 |
| --- | --- | --- |
| Windows | [Windows 构建](./windows.md) | 包含 EXE、DLL 和 data 的完整 Release 目录 |
| Linux | [Linux 构建](./linux.md) | 带 lib、data、启动器和图标的完整 bundle |
| macOS | [macOS 构建](./macos.md) | 内含后端库的完整 .app |
| Android | [Android 构建](./android.md) | 内置三个 arm64 原生文件的 APK |

仓库的 `bash build/build_all.sh desktop|android|all` 只是组合入口：`desktop` 构建当前宿主桌面端，`android` 仅运行 APK 打包脚本，`all` 依次做这两件事。**它不会在首次构建时自动生成 Android FFmpeg，也不会在一台机器上交叉编译所有桌面平台。** 初次 Android 构建先按教程运行原生编译。

应用能够启动后，还要确认后端连接、FFmpeg / ffprobe 可用，再用短素材完成一次探测和处理。[产物与构建排障](./troubleshooting.md)说明这些检查各自能证明什么。桌面常规开发命令在各平台页，其他代码检查入口见[开发指南](../development/index.md)。

## 源码依据

版本和依赖见 [GUI pubspec](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/pubspec.yaml)；后端要求见 [后端 CMake](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/CMakeLists.txt)和 [WAMR 配置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/runtime/CMakeLists.txt)。组合行为见[统一入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_all.sh)与[桌面脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_desktop.sh)，发布工具链见[发布工作流](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。
