# 在 Linux 上构建

本教程以 Ubuntu / Debian 的包管理命令为例，在 **x64 或 ARM64 的 Linux 宿主**上生成桌面 bundle。先完成[获取仓库和 SDK 准备](./index.md)。当前发布流程在 Ubuntu 22.04 构建 x64，在 Ubuntu 24.04 ARM64 构建 ARM64；需要兼容相同系统基线时，应使用对应的构建环境。

## 1. 安装工具和系统开发包

```sh
sudo apt update
sudo apt install git curl unzip xz-utils build-essential clang cmake ninja-build \
  pkg-config python3 binutils libgtk-3-dev libsecret-1-dev \
  libmpv-dev libunwind-dev libgstreamer1.0-dev \
  libgstreamer-plugins-base1.0-dev gstreamer1.0-plugins-good
```

这份列表包含当前 CI 的桌面依赖，并补上新机器需要的基本工具。GTK3 提供窗口与桌面集成，libsecret 用于凭据存储。当前音频试听通过 `just_audio_media_kit` / `media_kit_libs_linux` 加载系统 libmpv；GStreamer 包仍属于 CI 的依赖集合，不能用一套旧的纯 GStreamer 清单替换整个列表。

安装 Flutter SDK 后检查：

```sh
flutter --version
flutter doctor -v
cmake --version
ninja --version
pkg-config --modversion gtk+-3.0 libsecret-1
```

使用 CMake 3.20+，优先使用发布流程固定的 Flutter 3.50.0。只构建 Linux 桌面时无需 Android SDK。其他发行版要换成等价的开发包，系统桌面服务、D-Bus 会话和可用音频输出设备也需要在运行时存在。

## 2. 构建 Release bundle

从仓库根目录执行：

```sh
bash build/build_desktop.sh linux
```

脚本会解析 pub 依赖，执行 `flutter build linux --release`，再检查最终后端的架构、系统依赖、ABI 基线和 FFI 初始化。Linux Flutter CMake 已集成 C++ 后端，Debug 和 Release 都会一起构建，无需先手工复制另一份共享库。

若希望逐步查看构建输出，也可以使用等价的 Flutter 入口，**两种方式选一种即可**：

```sh
cd ffmpegpp_gui
flutter pub get
flutter build linux --release --no-pub
cd ..
```

手动构建成功后，再执行下一步的 bundle 检查。首次 CMake 配置可能获取固定版本 WAMR 源码；这是插件宿主的构建依赖，运行时不另外下载解释器。

## 3. 检查并启动产物

| 宿主架构 | 最终 bundle |
| --- | --- |
| `x86_64` | `ffmpegpp_gui/build/linux/x64/release/bundle` |
| `aarch64` / `arm64` | `ffmpegpp_gui/build/linux/arm64/release/bundle` |

以 x64 为例，从仓库根目录执行：

```sh
python3 build/linux/check_bundle.py \
  --bundle ffmpegpp_gui/build/linux/x64/release/bundle --arch x64 --smoke
./ffmpegpp_gui/build/linux/x64/release/bundle/ffmpegpp
```

ARM64 将路径中的 `x64` 与 `--arch x64` 都改为 `arm64`。检查器使用 `readelf`、`ldd` 和当前宿主的实际动态库加载器；因此应在能运行目标架构的机器上执行。成功会输出 bundle 可加载、依赖已解析，并在 `--smoke` 开启时输出 FFI 的 init / ready / ping 通过。

完整目录包括：

```text
bundle/
  ffmpegpp                 # 启动器，设置应用图标资源查找目录
  ffmpegpp_gui             # Flutter 主程序
  lib/libffmpegpp.so       # C++ 后端及其余 Flutter / 插件库
  data/                   # Flutter 资源
  share/                  # 图标和桌面条目
```

通过 `ffmpegpp` 启动器打开应用；不要运行 CMake 的中间可执行文件。分发时保留完整 bundle。验证器的 FFI 测试不启动图形界面，也不证明显示驱动、媒体文件访问和实际转码均正常，随后仍应在桌面会话中完成一次短素材处理。

## 4. 准备 FFmpeg 和音频运行依赖

桌面 C++ 后端构建不包含 FFmpeg 工具。Ubuntu / Debian 可安装系统版本：

```sh
sudo apt install ffmpeg
ffmpeg -version
ffprobe -version
```

确认所需编码器和滤镜在这份 FFmpeg 中存在。可移植 bundle 也可把带执行权限的 `ffmpeg`、`ffprobe` 放在主程序旁；如果它们动态链接系统库，接收机器必须具备对应依赖。应用也支持安装助手和自定义工具路径，见[安装与首次启动](../guide/installation.md)。

音频预览还需要系统 `libmpv.so.1` 或 `libmpv.so.2`。构建机安装 `libmpv-dev` 后通常已有运行库；在目标机按发行版安装 `libmpv1` 或 `libmpv2`。核心后端不链接 mpv，缺少它时可能仍能处理视频，但音频预览不能正常工作。可移植包不自动携带系统媒体库。

## 开发运行与架构选择

从仓库根目录进入 GUI 目录：

```sh
cd ffmpegpp_gui
flutter pub get
flutter run -d linux --no-pub
```

此路径也会编译并放置后端。修改 Dart 可使用 Flutter 的热重载；修改 C++ 后停止并重新运行应用，让新共享库被构建和加载。不要把 Release bundle 中旧的后端覆盖到 Debug 产物中。

当前 ARM64 发布使用 ARM64 runner 原生构建。要得到 ARM64 应用，需要相应架构的 Linux、Flutter SDK、桌面插件与原生依赖；在 x64 主机上改目录名或复制一份 x64 库不会完成交叉编译。

## 可选：打包为 deb

已检查的 x64 bundle 可直接交给仓库的 Python 打包工具；需要系统提供 `dpkg-deb`：

```sh
python3 build/linux/build_deb.py \
  --bundle ffmpegpp_gui/build/linux/x64/release/bundle \
  --version 6.0.0-beta3 --arch x64 \
  --output ffmpegpp_6.0.0-beta3_amd64.deb --icon make/FFmpeg++.png
dpkg-deb --info ffmpegpp_6.0.0-beta3_amd64.deb
```

ARM64 使用 `--arch arm64`、ARM64 bundle 和相应输出名。工具把应用安装到 `/opt/ffmpegpp`，创建系统启动器和桌面条目。包元数据声明 GTK3 与 **ffmpeg** 为必需依赖、`libmpv2 | libmpv1` 为推荐依赖；FFmpeg 不被复制进包内。使用 `apt install ./包名.deb` 可按系统策略解析依赖，直接使用 `dpkg -i` 不会自动补齐依赖。

需要兼容 CI 的旧系统基线时，不要用新系统编译的共享库替换产物。x64 检查器按 Ubuntu 22.04、ARM64 按 Ubuntu 24.04 检查后端 ABI；在更高版本系统上本地构建可能运行正常，同时仍因基线不符被发布检查拒绝。

## 源码依据

[Linux CMake 集成与安装规则](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/linux/CMakeLists.txt)、[桌面构建脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_desktop.sh)、[bundle 检查器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/linux/check_bundle.py)、[deb 打包器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/linux/build_deb.py)与[发布依赖和架构基线](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。启动或构建失败继续看[构建排障](./troubleshooting.md)。
