# 从源码构建

本章的桌面命令适用于 `qt-ui-port` 分支。Qt 6 Widgets 界面使用 C++20，通过 C ABI 调用 C++17 后端，由仓库根 CMake 一起构建。

| 分支 | 界面与构建范围 |
| --- | --- |
| `qt-ui-port` | Qt 桌面端，使用本章 Windows、Linux 和 macOS 教程 |
| `main` | 维护中的 Flutter 版本，旧 Flutter 与 Android 脚本需在此分支核对 |
| `mobile_UI` | 原生 Android 版本，按该分支的说明构建 |

保留的 [Android 构建](./android.md)与[通知附录](./android-notifications.md)描述 main 的 Flutter 实现。Qt 分支没有 Flutter 应用目录，三个桌面工作流也不构建 Android。

## 获取源码与工具链

```sh
git clone --branch qt-ui-port https://github.com/lvbaoshigao/FFmpeg_plus_plus.git
cd FFmpeg_plus_plus
git status --short
cmake --version
ninja --version
qmake -query QT_VERSION
python3 --version
```

以下命令默认从仓库根目录执行。每种桌面目标都在对应操作系统和架构上构建。

准备 CMake 3.21+、Ninja、支持 C++20 的编译器、Qt 6.8+ 和 zlib 开发包。当前工作流固定 Qt 6.8.2，依赖 Core、Gui、Widgets、Svg、Concurrent 和 Network，本地测试还需 Test。Linux 另需 Qt DBus、OpenSSL、OpenGL 和 XKB 开发依赖。

Python 3 用于部署与打包辅助脚本。完整测试还需要 Node.js、支持 wasm32 的 Clang、wasm-ld，以及 FFmpeg 和 ffprobe。Windows 使用 MSVC x64 和 Windows SDK，macOS 使用 Xcode 命令行工具及 Homebrew LLVM。自定义 Qt 安装可通过 CMAKE_PREFIX_PATH 指定，部署工具应来自同一套 SDK。

## 构建与本地验收

桌面脚本默认构建 Release，启用后端与 WASM 解释器，以最多两个进程编译，执行全部 CTest，再安装和检查产物。

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" bash build/build_desktop.sh
```

| 环境变量 | 用途 |
| --- | --- |
| FFMPEGPP_BUILD_TYPE | 默认 Release，可显式设为 Debug |
| FFMPEGPP_DESKTOP_PLUGINS | 默认 ON，可设 OFF 验证关闭解释器的构建 |
| FFMPEGPP_DESKTOP_TESTS | 本地默认 ON，OFF 时不构建测试程序或运行执行测试 |
| FFMPEGPP_DESKTOP_BUILD_DIR | 独立的 CMake 构建目录，默认位于 .qt-build |
| FFMPEGPP_DESKTOP_STAGE | 安装前缀，示例使用 artifacts/qt-stage |
| FFMPEGPP_DESKTOP_EVIDENCE | 测试截图、图文档及体积报告目录 |
| FFMPEGPP_LINUX_ABI_BASELINE | 本地默认 host，CI x64 使用 22.04，ARM64 使用 24.04 |

根 CMake 的 FFMPEGPP_BUILD_BACKEND 和 FFMPEGPP_ENABLE_PLUGINS 默认关闭。完整开发环境应显式开启，或使用桌面脚本。

```sh
cmake -S . -B .qt-build/debug -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug -DFFMPEGPP_BUILD_BACKEND=ON \
  -DFFMPEGPP_ENABLE_PLUGINS=ON -DBUILD_TESTING=ON
cmake --build .qt-build/debug --parallel 2
ctest --test-dir .qt-build/debug --output-on-failure --no-tests=error
```

保持完整 staging 相对路径。后端、Qt 平台插件和 TLS 后端都属于运行环境。具体依赖、启动和打包命令见 [Windows](./windows.md)、[Linux](./linux.md)、[macOS](./macos.md)。

## WASM 插件宿主是否需要额外安装

开启 FFMPEGPP_ENABLE_PLUGINS 后，CMake 将固定版本 WAMR 2.4.6 解释器静态编入后端。首次配置会下载固定提交并校验 SHA-256，补丁应用在私有构建目录。运行应用无需另装 iwasm。

离线源码可通过 `-DFFMPEGPP_WAMR_SOURCE_DIR=/absolute/path/to/wasm-micro-runtime` 指定，内容须符合固定提交和补丁要求。普通宿主不要求 WASI SDK，插件开发工具见[插件 SDK](../plugins/sdk.md)。

Qt 提供部分声明式操作与可视化裁切编辑器。通用 WASM 节点可编辑和保存，尚未接通 Qt 队列执行。后端编入解释器不会改变此范围，详见[插件能力](../plugins/api.md)。

## Actions 与缓存

三个桌面工作流都由 workflow_dispatch 手动触发，请选择 qt-ui-port 分支。

| 工作流 | 构建与产物 |
| --- | --- |
| Desktop Build (Manual) | 选择源码 ref 和桌面目标，构建 Release，上传 EXE、DEB 或 DMG，保留 7 天 |
| Build & Release | 校验 qt-版本号标签与提交，构建四种目标的 Release 安装包，保留 14 天，并创建草稿发布 |
| Quality Gate | 在 Ubuntu 22.04、24.04 上分别启用和关闭插件进行 Debug 构建与完整回归，仅上传测试日志 |

两个安装包工作流设置 FFMPEGPP_DESKTOP_TESTS=OFF，不编译测试程序，不执行 CTest、媒体测试或应用启动检查。仅上传安装器。结构、依赖与必要运行文件检查仍会执行，跨平台运行验收需单独完成。

三个工作流共享 sccache 0.23.0。系统、架构、Runner 镜像、Qt、编译器、构建配置和插件开关组成兼容系列。快照使用实际检出的 HEAD，手动源码 ref 也据此识别。新提交先恢复同系列的最近快照，再按源码和编译参数决定对象能否复用。

runner 临时目录中的对象缓存上限为 512 MiB，整个构建树与安装包不进入该缓存。工具安装、缓存恢复或服务连接失败时回退到正常编译。手动构建旧版本缺少缓存动作时跳过该步骤。最终链接、部署和压缩仍会执行，日志与摘要提供命中率统计。

Windows FFmpeg 使用独立的源码和运行库缓存，Qt SDK 也单独缓存。更改界面无需重编未变化的媒体工具。

## 清理与问题记录

仓库 build 目录包含构建脚本。清理前确认具体的 .qt-build 子目录或 staging 目录。更换生成器、架构或工具链时使用新的独立构建目录。

报告问题时附上系统、架构、源码提交、Qt 和编译器版本、执行命令与首个具体错误，隐藏令牌与代理凭据。继续参阅[构建排障](./troubleshooting.md)。
