# FFmpeg++ Flutter 界面

这是 FFmpeg++ 的 Flutter 子项目，包含桌面与 Android 的界面、平台工程、项目编辑、任务管理和扩展入口。当前版本为 **6.0.0-beta3+2**，通过 Dart FFI 加载仓库中的 C++17 后端；后端再调用 FFmpeg / ffprobe 处理媒体。

先阅读[项目介绍](../README.md)与[完整中文手册](../docs/index.md)。第一次构建从[克隆仓库与准备环境](../docs/build/index.md)开始，避免只复制本目录后遗漏后端源码与仓库构建脚本。

## 环境与依赖

[pubspec](pubspec.yaml)要求 **Dart `^3.13.0`、Flutter `>=3.47.0`**；CI 固定使用 **Flutter 3.50.0**，建议优先与其一致。Flutter 自带 Dart，不需要用另一份系统 Dart 替换它。

在本目录解析依赖并检查代码：

```sh
flutter --version
flutter pub get
flutter analyze --no-pub
```

本地 path 依赖位于随仓库提供的 third_party 目录，应保留其中补丁。不要在构建前擅自换回同名 hosted 包。标准 C++ 后端构建还会静态编入 WAMR 插件解释器；界面所需的 Flutter 包与原生插件宿主是两个依赖层。

## 选择开发目标

| 目标 | 开发入口与前置条件 | 完整教程 |
| --- | --- | --- |
| Linux x64 / ARM64 | 在本目录执行 `flutter run -d linux --no-pub`；Flutter CMake 会一起构建和安装后端，需先安装系统开发包 | [Linux](../docs/build/linux.md) |
| Windows x64 | 先编译后端，把 DLL 放进 Debug 运行目录，再执行 `flutter run -d windows --no-pub` | [Windows](../docs/build/windows.md) |
| macOS | 先编译匹配架构的后端，放进 Debug .app 的 Contents/MacOS，再执行 `flutter run -d macos --no-pub` | [macOS](../docs/build/macos.md) |
| Android arm64 | 先在 Linux x86_64 上运行根目录 Android 原生与 APK 脚本，准备 jniLibs，再连接 arm64 设备调试 | [Android](../docs/build/android.md) |

Dart 修改可使用 Flutter 热重载。C++ 或 FFmpeg 修改后需要重新编译原生文件、放入对应运行产物，并停止重启应用；热重载不会更新已加载的库。Release 产物、FFmpeg / ffprobe 的准备与安装包步骤见平台教程。

本项目没有在此提供可交付的 Flutter Web 或 iOS 构建流程；其他平台目录的存在不代表 FFI 后端和插件能力已经支持它们。

## 检查与定位问题

已解析依赖后，可按本次改动选择运行相关测试，例如在本目录使用 `flutter test --no-pub test/具体测试文件.dart`。完整测试与原生接口检查入口见[开发指南](../docs/development/index.md)，编译、动态库与工具路径问题见[构建排障](../docs/build/troubleshooting.md)。

主要入口是 [lib/main.dart](lib/main.dart)，FFI 封装位于 [native_bridge.dart](lib/services/native_bridge.dart)，后端源码在仓库的 [server_cpp](../server_cpp) 中。界面能启动、Dart 检查通过、原生库能加载和实际媒体任务通过，应分别验证。
