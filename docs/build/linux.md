# 在 Linux 上构建

本页适用于 qt-ui-port。需要对应架构的 Linux 宿主，CI 使用 Ubuntu 22.04 构建 x64、Ubuntu 24.04 构建 ARM64。构建环境决定最低系统 ABI，使用较新系统编译的产物可能无法运行在旧发行版。

## 准备依赖

Ubuntu / Debian 可先安装系统工具与开发包，再安装 Qt 6.8+ SDK。当前 CI 固定 Qt 6.8.2，完整模块要求见[构建入口](./index.md)。

```sh
sudo apt-get update
sudo apt-get install -y git curl build-essential cmake ninja-build clang lld \
  nodejs python3 ffmpeg zlib1g-dev libssl-dev fonts-noto-cjk \
  libgl1-mesa-dev libxkbcommon-dev libxcb-cursor0 libxcb-xkb1 \
  libxkbcommon-x11-0 libxcb-icccm4 libxcb-keysyms1 libxcb-shape0 \
  libxcb-xinerama0 libxcb-randr0 libxcb-render-util0
qmake -query QT_VERSION
cmake --version
ffmpeg -version
ffprobe -version
```

发行版默认的 Qt 可能低于 6.8，需确认实际 SDK。将 Qt 的 bin 加入 PATH，必要时设置 CMAKE_PREFIX_PATH。安装包部署 Qt OpenSSL TLS 插件及所需库，运行时仍需有效的系统证书和桌面会话。

## 构建与启动

从仓库根目录运行，脚本默认执行本地完整测试。

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" \
  bash build/build_desktop.sh linux
./artifacts/qt-stage/bin/ffmpegpp_qt
```

staging 中包含 bin/ffmpegpp_qt、bin/qt.conf、lib/ffmpegpp/libffmpegpp.so、Qt 平台与 TLS 插件及其依赖。保持完整目录。脚本会记录体积，Release 仅剥离 staging 副本中的非必要符号。

Linux 不随包编译 FFmpeg。运行媒体探测和处理前，需安装系统 FFmpeg 与 ffprobe，或在应用设置中配置有效路径。DEB 声明 ffmpeg 系统依赖。

## 检查与制作 DEB

将示例中的 x64 换成 arm64，可在相应宿主上打包 ARM64。host 基线只检查当前宿主，声明 Ubuntu 兼容性时应在对应构建环境中使用 22.04 或 24.04。

```sh
python3 build/linux/check_bundle.py \
  --bundle artifacts/qt-stage --arch x64 --baseline host --smoke
python3 build/linux/build_deb.py \
  --bundle artifacts/qt-stage --version 6.0.0-beta3 --arch x64 \
  --output ffmpegplusplus_6.0.0-beta3_linux-x64.deb --icon make/FFmpeg++.png
```

包名为 ffmpegplusplus，文件安装到 /opt/ffmpegplusplus。菜单项与图标名也为 ffmpegplusplus，ffmpegpp 命令保留为兼容入口。DEB 声明对旧 ffmpegpp 包的 Replaces 和 Breaks，迁移前仍应核对已安装包名并备份配置。

需要安装测试时使用包管理器解析系统依赖。

```sh
sudo apt-get install ./ffmpegplusplus_6.0.0-beta3_linux-x64.deb
ffmpegplusplus
```

桌面安装包 Actions 默认 Release，仅上传 DEB，跳过执行测试。完整 Debug 回归通过独立 Quality Gate 运行。缓存与构建变量见[构建入口](./index.md#actions-与缓存)。

## 调试与历史分支

开发时使用根 CMake 的独立 Debug 构建目录，命令见[本地验收](./index.md#构建与本地验收)。纯编译成功后仍需验证图形启动、后端、网络及短素材任务。

main 的 Flutter Linux 构建与 mobile_UI 的原生 Android 构建不适用本页命令。旧文档中的 ffmpegpp_gui/build/linux 路径属于 Flutter 分支。继续参阅[构建排障](./troubleshooting.md)。
