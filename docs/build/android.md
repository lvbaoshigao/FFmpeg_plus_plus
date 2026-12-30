# 构建 Android APK

> 本页保留 main 分支的 Flutter Android 构建流程。请在 main 检出中核对并执行，文中的版本与路径不适用于当前 Qt 分支。原生 Android 版本位于 mobile_UI，按该分支的说明构建。

Android 使用与桌面不同的构建链：先在 **Linux x86_64 宿主**交叉编译 FFmpeg、ffprobe 与 C++ 后端，再让 Flutter / Gradle 将它们装入 APK。本教程需使用 main 分支的完整 Flutter 工程和对应 SDK，所有命令从该分支的仓库根目录执行。

当前配置只支持 **arm64-v8a**，最低系统为 **Android API 26（Android 8.0）**。当前原生脚本硬编码 NDK 的 `prebuilt/linux-x86_64` 路径，不能直接当成 macOS 或 Windows 原生命令使用。只安装 x86_64 模拟器不能验证这份 arm64 包。

## 1. 准备宿主工具和 Android SDK

准备 Flutter（推荐 CI 的 3.50.0）、JDK 17（与 CI 一致）、Android SDK、SDK 命令行工具和 platform-tools。Gradle Wrapper 已在仓库中，不需要先安装系统 Gradle。当前工程使用 Gradle **9.3.1**、Android Gradle Plugin **9.1.1**，Java / Kotlin 的编译目标为 **17**。

在 Ubuntu / Debian 宿主上准备原生工具：

```sh
sudo apt update
sudo apt install build-essential cmake make pkg-config python3 git curl \
  tar gzip bzip2 xz-utils unzip binutils
```

原生脚本明确使用 `/usr/bin/gcc` 作为宿主编译器、`/usr/bin/pkg-config` 做依赖探测；需要这些路径实际存在。脚本会下载并构建源码，而不是从宿主系统 FFmpeg 包复制 Android 二进制。

### 显式设置路径

下列两处 `/path/to/...` 必须替换为本机真实安装路径，SDK 路径也按实际位置调整。缓存放在一个有足够空间、路径不含空格的可写目录；原生脚本仍有未加引号的路径展开。

```sh
export JAVA_HOME='/path/to/jdk-17'
export ANDROID_HOME='/path/to/android-sdk'
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export FLUTTER_BIN='/path/to/flutter/bin'
export FFMPEGPP_CACHE="$PWD/../ffmpegpp-android-build"
export GRADLE_USER_HOME="$FFMPEGPP_CACHE/gradle-home"
export PUB_CACHE="$FFMPEGPP_CACHE/pub-cache"
export ANDROID_USER_HOME="$FFMPEGPP_CACHE/android-user"
export NDK_HOME="$ANDROID_HOME/ndk/26.1.10909125"
export PATH="$FLUTTER_BIN:$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
mkdir -p "$FFMPEGPP_CACHE" "$GRADLE_USER_HOME" "$PUB_CACHE" "$ANDROID_USER_HOME"

java -version
flutter --version
flutter doctor -v
```

设置这些变量能避免环境脚本退回开发者机器的路径。`FLUTTER_BIN` 指的是 Flutter 的 **bin 目录**，不是 Flutter 根目录或 flutter 文件本身。`FFMPEGPP_CACHE` 默认原本与仓库同级；这里显式指定便于查看日志与迁移缓存。首次 Gradle 构建本身可能占用 4–6 GB，原生源码和编译产物还会继续占用空间。

### 两个 NDK 与三个 API 概念

```sh
sdkmanager --install 'platform-tools' 'ndk;26.1.10909125' 'ndk;28.2.13676358'
sdkmanager --licenses
```

| 配置 | 当前值 | 用途 |
| --- | --- | --- |
| 原生脚本 `NDK_HOME` | CI 使用 `26.1.10909125` | 交叉编译 FFmpeg 及后端 |
| Gradle `ndkVersion` | `28.2.13676358` | 满足 Flutter / Android 工程打包所需工具链；不重编已准备的三个原生文件 |
| 原生 `API` 与应用 `minSdk` | `26` | 原生链接目标和最低 Android 系统版本 |
| 应用 `compileSdk` / `targetSdk` | 来自所选 Flutter SDK 的默认值 | 应用编译和目标行为；不能用最低 API 26 代替 |

还要安装所选 Flutter 要求的 SDK 平台与 build-tools，按 `flutter doctor -v` 及实际构建提示补齐。仓库对旧 file-picker 插件的兼容补丁会把其过低的 compileSdk 提高到至少 36；不要因此把应用 minSdk 或原生 API 改成 36。

部分历史注释把原生 NDK 叫作 r26d，但 CI 实际安装的是表中的 **26.1.10909125**；复现 CI 请以命令和版本号为准。两个 NDK 不能共用静态库缓存。原生脚本会把依赖安装到所选 NDK 的 `toolchains/llvm/prebuilt/linux-x86_64/sysroot/usr/local`，因此该 NDK 应归当前用户可写；优先使用用户自己安装的专用 NDK，不要对系统 SDK 目录盲目递归提权修改。

## 2. 交叉编译三个原生文件

```sh
JOBS=2 bash build/android/build_ffmpeg.sh
```

`JOBS` 默认为 2，用于控制 Make / CMake 并行度，可按机器内存和 CPU 调整。首次执行会准备 x264、x265、LAME、Opus、libwebp 和 **FFmpeg n8.0**，再构建启用 WAMR 插件宿主的 FFmpeg++ 后端。源码归档和日志保存在缓存目录，后端还用源码摘要判断是否需要重编。

成功后检查：

```sh
test -s "$FFMPEGPP_CACHE/dist/libffmpegpp.so"
test -s "$FFMPEGPP_CACHE/dist/libffmpeg.so"
test -s "$FFMPEGPP_CACHE/dist/libffprobe.so"
"$NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" \
  -lW "$FFMPEGPP_CACHE/dist/libffmpeg.so"
```

三个 `test` 应返回 0。`readelf` 输出应包含指向 `/system/bin/linker64` 的程序解释器。产物职责为：

| 缓存中的文件 | 实际形态 |
| --- | --- |
| `dist/libffmpegpp.so` | Dart FFI 加载的 C++ 共享库，内嵌 WAMR |
| `dist/libffmpeg.so` | FFmpeg 的 Android arm64 PIE 可执行程序，以 .so 名称打包 |
| `dist/libffprobe.so` | ffprobe 的 Android arm64 PIE 可执行程序，以 .so 名称打包 |

后两个文件不是普通共享库，也不是可直接在 Linux 宿主运行的桌面 FFmpeg。编解码库静态链接到工具中，但工具本身保留 Android 动态程序解释器；不能改成缺少解释器的静态 PIE。原生脚本会拒绝缺解释器、依赖 `libc++_shared.so` 或缺 MediaCodec 编码标识的工具产物。

当前 Android FFmpeg 配置关闭自身的网络协议支持；这不等于 Flutter 界面不能联网，也不要因此假定它可以直接处理网络媒体 URL。H.264 / HEVC 的 MediaCodec 编码器虽然在构建配置中启用，具体能力仍要在设备上验证。

## 3. 打包 Release APK

原生步骤全部成功后运行：

```sh
bash build/android/build_apk.sh
```

脚本会从缓存 dist 同步文件到应用的 `jniLibs/arm64-v8a`，检查插件宿主和 MediaCodec 标识，解析 pub 依赖，写入 SDK / Flutter 路径与版本信息，对需要的旧 file-picker Android 实现应用兼容补丁，再通过 Gradle 执行 `:app:assembleRelease`。补丁会按实际包配置修改 pub 缓存中的旧依赖；需要隔离时使用前面指定的独立 `PUB_CACHE`。

脚本在缺少带 WAMR 的 dist 后端时立即报错，不会退回仓库中的旧后端。GUI 或 C++ 修改后，也应先重跑原生脚本，更新源码摘要对应的后端，再打包；只重跑 Flutter 不会为旧二进制补上运行时。

最终输出：

```text
ffmpegpp_gui/build/app/outputs/flutter-apk/app-release.apk
```

当前 `6.0.0-beta3+2` 会被写成 `versionName=6.0.0-beta3`、`versionCode=2`。脚本从 pubspec 同步这个版本，发布升级时要递增构建号。`bash build/build_all.sh android` 等价于本节的 APK 入口，**不包含上一节的原生初次构建**。

安装时 Android 会把三个 .so 名称文件解压到 nativeLibraryDir，后端由 FFI 加载，两个工具按可执行程序调用。不要把它们改为普通 Flutter assets 再期待同样的执行权限。

## 4. 在 arm64 设备验证

连接可用的 arm64 Android 设备，启用 USB 调试并授权：

```sh
adb devices
adb install -r ffmpegpp_gui/build/app/outputs/flutter-apk/app-release.apk
```

先确认安装、后端连接与内置工具自检，再用短素材检查选择文件、探测、处理、输出访问和后台任务。通知与厂商卡片是单独的验证项，见[Android 任务进度通知](./android-notifications.md)。构建通过或二进制中存在编码器字符串，都不能替代设备执行结果。

Dart 界面开发可在同一终端、保留上述环境和已同步的原生文件后运行：

```sh
cd ffmpegpp_gui
flutter devices
flutter run -d YOUR_ARM64_DEVICE_ID --no-pub
```

把设备 ID 换成上一条命令列出的 arm64 设备。`flutter run` 使用 Debug 构建；Release 特有问题仍应安装上一节生成的 APK 重现。C++ 或 FFmpeg 改动需要重新生成原生文件、同步并重装应用，热重载不会更新已加载的 .so。

## 正式签名

本地缺少签名配置时，当前 Release 构建会输出警告并回退到 Debug key，适合本机测试。正式分发要复制签名模板并填写真实值：

```sh
cp ffmpegpp_gui/android/key.properties.example ffmpegpp_gui/android/key.properties
```

配置包含 `keyAlias`、`keyPassword`、`storeFile`、`storePassword`。`storeFile` 按 Android app 模块解析，例如密钥库放在 android 目录时写 `../ffmpegpp-release.jks`。保存密钥库和密码，不提交到仓库。正式发布工作流要求四个签名 secret 齐全，缺少会在编译前失败；它与本地允许 Debug 签名的行为不同。

已安装版本使用不同签名时，`adb install -r` 可能拒绝覆盖；使用相同签名或专用测试设备处理，不要为了排错直接删除用户数据。

## 源码依据

[环境变量](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/env.sh)、[FFmpeg 与后端交叉编译](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/build_ffmpeg.sh)、[APK 打包](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/build_apk.sh)、[依赖兼容补丁](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/patch_pubcache.sh)、[应用 Gradle 配置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/build.gradle.kts)、[Gradle 插件版本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/settings.gradle.kts)、[签名模板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/key.properties.example)与[CI 工具链及签名](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。构建失败时见[排障](./troubleshooting.md)。
