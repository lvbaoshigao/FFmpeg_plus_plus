# 在 macOS 上构建

本页适用于 qt-ui-port。请使用 macOS 原生宿主和与 Qt SDK 相同的目标架构，先完成[通用工具链准备](./index.md)。

## 准备工具

安装 Xcode 命令行工具、CMake 3.21+、Ninja、Python 3、Node.js、Qt 6.8+ 和 zlib。Qt 组件和当前 CI 版本见[构建入口](./index.md)。

当前工作流使用 Homebrew 提供 FFmpeg 与 LLVM 18。确保 LLVM 的 clang 和 wasm-ld 可用，插件测试需要 wasm32 支持。

```sh
xcode-select --install
brew install cmake ninja python node ffmpeg llvm@18
export PATH="$(brew --prefix llvm@18)/bin:$PATH"
export CLANG="$(brew --prefix llvm@18)/bin/clang"
qmake -query QT_VERSION
ffmpeg -version
ffprobe -version
```

已安装命令行工具时可跳过第一条。将对应 Qt SDK 的 bin 加入 PATH，确保 qmake 和 macdeployqt 来自同一安装。自定义位置可通过 CMAKE_PREFIX_PATH 指定。

## 构建应用

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" \
  bash build/build_desktop.sh macos
open artifacts/qt-stage/FFmpeg++.app
```

本地脚本默认 Release、插件开启并执行完整 CTest。安装后通过 macdeployqt 收集依赖，后端位于 Contents/Frameworks/libffmpegpp.dylib，Qt 插件位于 Contents/PlugIns。应用使用临时签名并验证签名结构，启用测试时还会检查 TLS、后端和启动。

运行媒体任务还需可用的 FFmpeg 和 ffprobe。当前工作流通过 Homebrew 安装它们，macOS 打包步骤没有单独复制这两个可执行程序。通过 Finder 启动时请核对 GUI 可见的 PATH，必要时在应用设置中配置绝对路径。

保留整个 FFmpeg++.app。面向其他机器正式分发前，需完成自身发布身份对应的签名、公证和目标机验收。

## 制作 DMG

确认应用已组装和验证后，使用新的暂存目录打包。

```sh
mkdir -p artifacts/dmg-staging
ditto artifacts/qt-stage/FFmpeg++.app artifacts/dmg-staging/FFmpeg++.app
ln -s /Applications artifacts/dmg-staging/Applications
hdiutil create -volname "FFmpeg++" -srcfolder artifacts/dmg-staging \
  -ov -format UDZO ffmpegplusplus_6.0.0-beta3_macOS.dmg
```

重跑前检查暂存目录中的旧应用与链接。DMG 只包装已部署应用，制作 DMG 不执行正式签名和公证。

安装包 Actions 默认 Release，跳过执行测试，仅上传 DMG。sccache 缓存、手动源码 ref 和独立 Quality Gate 见[构建入口](./index.md#actions-与缓存)。

## 调试与历史分支

Debug 构建也使用仓库根 CMake。修改后端或部署内容后需重建并重新安装，改变已签名应用的内容后还需重新签名。

旧文档中的 Flutter macOS Runner、Swift Package Manager 和 ffmpegpp_gui.app 属于 main。mobile_UI 是独立原生 Android 分支。继续参阅[构建排障](./troubleshooting.md)。
