# 在 macOS 上构建

本教程需要 **macOS 宿主**，目标是得到内含 C++ 后端的 `ffmpegpp_gui.app`。先完成[获取仓库和 SDK 准备](./index.md)。macOS 工具链不能由 Linux 或 Windows 上修改 Flutter 目标名称代替。

## 1. 准备 Xcode 和编译工具

安装完整 Xcode、命令行工具、CMake 3.20+ 和 Flutter，优先使用 CI 固定的 Flutter 3.50.0。按 Xcode 提示完成首次初始化与许可配置，再检查：

```sh
xcode-select -p
xcodebuild -version
xcrun --find clang
xcrun --sdk macosx --show-sdk-path
cmake --version
flutter --version
flutter doctor -v
```

当前 Xcode 工程使用 **Swift Package Manager** 集成 Flutter 插件，没有仓库维护的 Podfile；不要把旧教程中的 `pod install` 作为此工程的固定步骤。Flutter 依赖解析和平台构建负责生成相应包配置。

工程中的部署目标为 macOS 10.15，但选用的 Flutter、Xcode 和插件还可能提高实际构建或运行要求；这个工程字段不是所有旧 macOS 机器都已验证可运行的承诺。

## 2. 选择后端架构并编译

只需本机开发时，可从仓库根目录运行 `bash build/build_desktop.sh macos`；它依次构建本机架构后端、Release 界面、复制后端并精简调试符号。下面的手动流程沿用 CI，显式构建包含 **x86_64 与 arm64** 的后端，便于核对各步骤；两种方式选一种即可。

```sh
cmake -S server_cpp -B server_cpp/build_macos -G 'Unix Makefiles' \
  -DCMAKE_BUILD_TYPE=Release \
  '-DCMAKE_OSX_ARCHITECTURES=x86_64;arm64' \
  -DCMAKE_C_COMPILER="$(xcrun --find clang)" \
  -DCMAKE_CXX_COMPILER="$(xcrun --find clang++)" \
  -DCMAKE_OSX_SYSROOT="$(xcrun --sdk macosx --show-sdk-path)"
cmake --build server_cpp/build_macos --parallel "$(sysctl -n hw.ncpu)"
lipo -archs server_cpp/build_macos/libffmpegpp.dylib
```

最后一条用于确认 dylib 实际包含的架构。首次配置会准备固定源码的 WAMR；离线源码参数见[构建准备](./index.md#wasm-插件宿主是否需要额外安装)。若仅构建一种架构，将 CMake 架构值改为 `arm64` 或 `x86_64`，并与后续 Flutter 应用一致；不要把不同架构缓存混在同一构建目录复用。

## 3. 构建并组装应用

```sh
cd ffmpegpp_gui
flutter pub get
flutter build macos --release --no-pub
cd ..

APP='ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app'
cp server_cpp/build_macos/libffmpegpp.dylib "$APP/Contents/MacOS/libffmpegpp.dylib"
test -f "$APP/Contents/MacOS/libffmpegpp.dylib"
lipo -archs "$APP/Contents/MacOS/ffmpegpp_gui"
lipo -archs "$APP/Contents/MacOS/libffmpegpp.dylib"
otool -L "$APP/Contents/MacOS/libffmpegpp.dylib"
```

每个构建命令都应成功后再进入下一步。应用和后端至少应包含你要运行的同一种架构；声称 Universal 分发前，也要检查 Flutter 主程序和随包插件是否包含两种架构。给后端指定 Universal 参数，不会自动改变其他二进制的架构。

后端放在 **Contents/MacOS**，与应用主程序相邻。不要只复制到 Frameworks：当前启动代码从可执行文件附近查找后端。保留完整 .app 内的 Frameworks、Resources 等内容。

## 4. 准备 FFmpeg 与运行前签名检查

C++ 和 Flutter 构建都不会替 macOS 应用编译 FFmpeg / ffprobe。可使用已经安装的系统工具，并确认从当前终端可执行：

```sh
ffmpeg -version
ffprobe -version
```

Finder 启动应用时的环境可能不同于终端。可以在应用中配置工具的绝对路径，或准备可随包运行的工具。在可写的构建产物中，把已准备好且架构匹配的 `ffmpeg`、`ffprobe` 放入 `Contents/MacOS`，保留执行权限，并用 `otool -L` 检查它们依赖的 dylib。单独复制 Homebrew 的可执行文件不保证可移植，其依赖可能仍指向本机 Homebrew 前缀。

**复制后端、加入工具或 strip 都会改变签名覆盖的内容。** 当前项目和 CI 没有配置 Developer ID 证书、公证与 stapling 的完整发布过程。本机开发可在全部组装完成后使用临时签名，并检查包结构：

```sh
APP='ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app'
codesign --force --deep --sign - \
  --entitlements ffmpegpp_gui/macos/Runner/Release.entitlements "$APP"
codesign --verify --deep --strict --verbose=2 "$APP"
open "$APP"
```

这里的 `-` 是 ad-hoc 签名，用于本机检查，不提供 Developer ID 身份或 Apple 公证。面向其他机器分发时，需要按自己的身份和权限要求逐层签署嵌套代码，再完成公证并在干净机器检查 Gatekeeper 行为；不能把“生成 DMG”当作这些流程已经完成。

启动后检查后端连接，再用短素材完成导入、媒体探测与处理。

## 开发运行与原生改动

Dart 界面开发需要 Debug 应用中也能找到后端。先完成上面的后端构建，再从仓库根目录执行：

```sh
cd ffmpegpp_gui
flutter pub get
flutter build macos --debug --no-pub
cp ../server_cpp/build_macos/libffmpegpp.dylib \
  build/macos/Build/Products/Debug/ffmpegpp_gui.app/Contents/MacOS/libffmpegpp.dylib
flutter run -d macos --no-pub
```

Flutter 的 Debug 签名与宿主环境有关；若加载复制后的库时报签名错误，先退出应用，对最终 Debug .app 使用上一节相同的本机签名方式，并将 entitlements 换成 `Runner/DebugProfile.entitlements`。修改 C++ 后重新编译并复制，停止并重启应用；热重载不会更新已加载的 dylib。

## 可选：制作 DMG

确认 .app 组装和所需签名完成后，从仓库根目录准备一个新的暂存目录：

```sh
mkdir -p dmg_staging
cp -R ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app dmg_staging/
ln -s /Applications dmg_staging/Applications
hdiutil create -volname 'FFmpeg++' -srcfolder dmg_staging \
  -ov -format UDZO 'FFmpeg++_v6.0.0-beta3_macOS.dmg'
```

以上按首次创建暂存目录编写；重跑前检查其中是否已有旧 .app 或 Applications 链接。DMG 只包装这份已组装的 .app，不额外下载 FFmpeg，也不替换后端。不要把整个 Release 目录打包进去：旁边可能还有无须分发的 dSYM。仓库桌面脚本会进行符号精简；手动精简应放在最终签名前。

## 源码依据

[桌面构建脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_desktop.sh)、[Xcode 工程与 Swift 包集成](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/macos/Runner.xcodeproj/project.pbxproj)、[应用名称](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/macos/Runner/Configs/AppInfo.xcconfig)、[Release 权限](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/macos/Runner/Release.entitlements)、[原生库查找](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/main.dart)与[macOS 发布流程](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。进一步排错见[构建排障](./troubleshooting.md)。
