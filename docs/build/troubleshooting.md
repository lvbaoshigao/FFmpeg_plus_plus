# 构建产物与常见错误

构建成功需要分层确认：工具链能运行、编译完成、应用内原生库可加载、FFmpeg / ffprobe 可执行，最后才是实际媒体任务通过。遇到失败时先找日志中的**首个具体错误**；最后一行 build failed、Gradle failed 或 CMake Error 通常只是失败汇总。

本页与[Windows](./windows.md)、[Linux](./linux.md)、[macOS](./macos.md)、[Android](./android.md)教程配合使用。命令没有标注时从仓库根目录执行。

## 先核对产物放置

| 平台 | 应用产物 | 后端必须在何处 |
| --- | --- | --- |
| Windows x64 | `ffmpegpp_gui/build/windows/x64/runner/Release` | 与 EXE 相邻的 `ffmpegpp.dll` |
| Linux x64 | `ffmpegpp_gui/build/linux/x64/release/bundle` | `lib/libffmpegpp.so` |
| Linux ARM64 | `ffmpegpp_gui/build/linux/arm64/release/bundle` | `lib/libffmpegpp.so` |
| macOS | `ffmpegpp_gui/build/macos/Build/Products/Release/ffmpegpp_gui.app` | `Contents/MacOS/libffmpegpp.dylib` |
| Android | `ffmpegpp_gui/build/app/outputs/flutter-apk/app-release.apk` | APK 的 `lib/arm64-v8a/libffmpegpp.so` |

Windows、Linux 保留完整运行目录，macOS 保留整个 .app。不要只分发主程序；Flutter 引擎、原生插件、data 资源也是产物的一部分。Debug 运行使用另一个目录，Windows 与 macOS 仍需把后端放入对应 Debug 产物。

桌面 FFmpeg 工具与后端是分开的文件。可用系统 PATH、应用配置或程序旁的工具；macOS GUI 环境下尤应检查绝对路径。Android 的两个工具以 `libffmpeg.so` / `libffprobe.so` 名称随 APK 安装，不能拿桌面可执行文件替换。

## 一组低成本检查

先检查实际命中的 SDK，不要只看编辑器显示的版本：

```sh
flutter --version
flutter doctor -v
cmake --version
```

当前 pubspec 为 `6.0.0-beta3+2`，要求 Dart `^3.13.0` 与 Flutter `>=3.47.0`；CI 固定 Flutter 3.50.0。终端中可用多套 Flutter 时，确认 PATH 指向预期版本。

GUI 依赖解析和 Dart 静态分析：

```sh
cd ffmpegpp_gui
flutter pub get
flutter analyze --no-pub
cd ..
```

pub 解析失败时不要继续让后续构建使用旧 package_config。静态分析检查 Dart 代码，不编译、复制或验证你的桌面后端。

已得到 Linux x64 bundle 时：

```sh
python3 build/linux/check_bundle.py \
  --bundle ffmpegpp_gui/build/linux/x64/release/bundle --arch x64 --smoke
```

ARM64 同时替换路径和架构参数。此检查会查看实际 ELF 架构、系统依赖、ABI 基线和 FFI 初始化，要求宿主能运行对应架构。它不运行图形界面，也不处理媒体。

桌面另外检查实际要使用的工具：

```sh
ffmpeg -version
ffprobe -version
```

上面只验证 PATH 中的工具。应用配置了绝对路径或携带工具时，要用**那份文件的完整路径**重跑 `-version`。一个工具存在、另一个缺失，仍会造成“能够启动但不能探测”之类故障。

## 按错误类型处理

| 症状或首个错误 | 检查与处理 |
| --- | --- |
| Dart / Flutter 版本不满足 | 比较实际 `flutter --version` 与约束；优先使用完整 Flutter SDK 随附的 Dart |
| 本地 path 包不存在 | 确认完整仓库与 GUI 内 third_party 一起获取，工作目录正确；不是默认要求额外初始化子模块 |
| pub 下载失败或缓存损坏 | 修复当前依赖源、代理或缓存目录权限后重跑 pub get；不要跳过解析继续编译 |
| WAMR 下载、SHA-256 或补丁片段不匹配 | 使用运行时配置固定的源码提交；离线 override 也不能随意换版本，见[插件宿主构建参数](./index.md#wasm-插件宿主是否需要额外安装) |
| Windows 找不到 cl、NMake、SDK 或 vswhere | 补齐 Visual Studio C++ 组件，使用 PowerShell 后端脚本初始化 x64 环境 |
| Windows 更换 MSVC 后 CMake 缓存冲突 | 使用脚本的缓存指纹检查；确认执行的是当前 checkout 的脚本，不要继续打包旧 DLL |
| Linux 找不到 GTK、libsecret 或 pkg-config 包 | 安装相应开发包，先用 `pkg-config --modversion gtk+-3.0 libsecret-1` 检查，再构建 |
| Linux 音频预览缺 libmpv | 运行机安装相应 libmpv1 / libmpv2 并检查音频服务；核心后端和视频任务通过不能证明播放器可用 |
| Linux ABI / GLIBC 版本不兼容 | x64 发布基线为 Ubuntu 22.04、ARM64 为 24.04；在匹配或更旧的受支持构建环境重建，不能用新系统库覆盖旧基线产物 |
| Linux 不能打开窗口或驱动错误 | 检查桌面会话、DISPLAY / Wayland、D-Bus、GTK 与显卡驱动；先区分显示故障与后端加载故障 |
| macOS wrong architecture / incompatible architecture | 用 `lipo -archs` 分别检查主程序、后端和插件；目标机器需要三者都具备相应架构 |
| macOS code signature invalid / library load disallowed | 检查复制或 strip 后是否改变了已签名内容，组装后重新执行适合本机或发布身份的签名流程 |
| macOS 无 nproc | 当前脚本使用 `sysctl -n hw.ncpu`；核对实际脚本来源，不要套用旧命令 |
| 应用打开但后端未连接 | 检查上表中的库位置、架构、修改时间、动态依赖和签名；仅完成 Flutter 构建不能证明后端已部署 |
| 后端已连接但探测或处理失败 | 检查实际 ffprobe / ffmpeg 路径、执行权限、素材路径与输出目录权限、所需编码器和滤镜 |

### Android 专项错误

| 症状或首个错误 | 检查与处理 |
| --- | --- |
| 仍尝试开发者机器的绝对工具链路径 | 显式设置 JAVA_HOME、ANDROID_HOME、FLUTTER_BIN 和缓存变量，再运行脚本 |
| 不能找到 NDK 的 linux-x86_64 工具链 | 原生脚本要求 Linux x86_64 宿主；确认 NDK_HOME 指向 26.1 的正确根目录 |
| NDK sysroot/usr/local 写入失败 | 原生脚本要在这里安装静态依赖，使用当前用户可写的专用 NDK |
| SDK、local.properties、Gradle plugin 路径错误 | 确认 Android SDK 和 Flutter bin 路径；APK 脚本会根据实际 Flutter 可执行文件写入路径，不要只手工复制旧 local.properties |
| 缺少 dist/libffmpegpp.so 或插件运行时 | 先运行原生构建；必须使用启用 WAMR 的新后端，不会回退到仓库里旧 jniLibs |
| 缺少 ffmpeg / ffprobe 文件 | 确认原生步骤完整成功后再打包；Flutter / Gradle 不负责生成这两个工具 |
| 缺 h264_mediacodec、libwebp 或 PT_INTERP | 查看原生 configure / make 日志，使用正确 NDK 和参数重建；不要跳过检查强行打包 |
| 内置工具执行 SIGSEGV 或缺 libc++_shared.so | 核对来自脚本的 arm64 PIE 产物、解释器和动态依赖，不能替换为无解释器的静态 PIE 或桌面文件 |
| 429、临时网络故障、daemon 消失或内存不足 | 检查下载源、Gradle 缓存空间和可用内存；脚本仅对识别出的暂时性失败有限重试 |
| Release 日志提示 DEBUG key | 本地没有正式签名配置，按[Android 签名步骤](./android.md#正式签名)配置后重建；发布 CI 则要求签名 secret 齐全 |
| 安装提示 ABI 不兼容 | 当前包仅 arm64-v8a，需要匹配设备，x86_64 模拟器不能直接替代 |
| 安装更新提示签名不一致 | 使用同一签名，或在独立测试环境处理旧包；卸载会清除应用数据，不能作为默认排错步骤 |

原生日志在 `FFMPEGPP_CACHE` 下，例如 `ffmpeg_config.log`、`ffmpeg_make.log`、`server_cpp_cmake.log`、`server_cpp_make.log`；FFmpeg 的详细依赖探测还有 `src/ffmpeg/ffbuild/config.log`。APK 重试器会在输出中打印每次尝试的临时日志位置。

Gradle 重试默认最多 5 次，初始等待 20 秒，最多等待 180 秒；编译或配置错误会立即保留实际退出码并停止。调整重试次数不会修复确定性错误。

## 避免错误的清理方式

仓库根的 `build` **包含构建脚本**，不是只有产物的可删除目录。排错前先确认你要处理的精确缓存目录。更换生成器、架构或工具链时，应使用新的独立构建目录，或按平台脚本的受控缓存检查处理，不要无差别删除仓库目录。

`flutter clean` 不能替你准备 FFmpeg 或修复 NDK，之后还需重新解析 pub 依赖、编译界面，并按平台要求放入后端。已有未提交源码改动时，不要为了“恢复环境”执行会覆盖工作区的 Git 操作。

## 记录可复现的问题

提交问题时提供操作系统与 CPU 架构、源码提交或标签、是否有工作区改动、Flutter / Dart / CMake / NDK 版本、执行目录、完整命令、首个错误及附近日志。运行故障再加上后端实际路径、工具路径、短素材步骤与结果。

日志中的路径可以适当脱敏。不要附带 key.properties、密钥库、AI Key 或包含秘密值的环境变量输出。

## 源码依据

[原生库查找](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/main.dart)、[工具路径选择](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/ffmpeg_installer.dart)、[Linux 产物检查](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/linux/check_bundle.py)、[MSVC 缓存检查](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/windows/build_backend.ps1)、[Android 原生校验](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/build_ffmpeg.sh)与[Gradle 重试策略](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/gradle_retry.sh)。
