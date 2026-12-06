# FFmpeg++ 统一构建脚本

本目录集中管理 **Windows 桌面端 / Linux 桌面端 / Android 移动端** 的构建脚本。
默认开发环境将代码放在工作区，将缓存与工具链放在 sdb2；相关路径可通过环境变量配置。

## 目录结构

```
build/
├── build_all.sh            # 一键三端入口（all | desktop | android）
├── build_desktop.sh        # 桌面端一键构建（server_cpp + flutter build）
├── android/                # Android 端
│   ├── env.sh              # 公共环境：自动定位仓库根/缓存根 + 工具链
│   ├── build_ffmpeg.sh     # 交叉编译内置 ffmpeg/ffprobe + libffmpegpp.so（arm64）
│   ├── build_apk.sh        # SDK 路径、依赖与 APK；网络/资源失败才重试
│   ├── gradle_retry.sh     # 保留实际退出码，有界指数退避
│   ├── gradle-repositories.init.gradle # 主构建与 included build 的仓库策略
│   └── patch_pubcache.sh   # 按实际 package_config 幂等修补旧插件
└── windows/                # GitHub Actions 与本地 PowerShell 构建入口
    ├── setup_msvc.ps1     # 当前 MSVC/SDK 环境与缓存指纹
    ├── build_backend.ps1  # 验证工具链缓存；配置失败立即停止
    └── test_build_backend.ps1 # 无编译器依赖的构建脚本契约测试
```

## 快速开始

```bash
# 一键构建全部（桌面端 + Android APK）
build/build_all.sh all

# 只构建 Android APK
build/build_all.sh android

# 只构建桌面端（自动探测 Linux/Windows）
build/build_all.sh desktop

# Android 分步：先交叉编译 ffmpeg/后端（只需一次，产物在缓存根/dist/）
build/android/build_ffmpeg.sh
# 再构建 APK（自动补齐 jniLibs、自动打 file_picker 补丁、OOM 自动重试）
build/android/build_apk.sh
```

## GitHub Actions（全部手动触发）

检查、构建和文档部署均仅保留 `workflow_dispatch`，push / pull request 不会自动启动工作流。
工作流提交到默认分支后，在仓库 **Actions → 选择工作流 → Run workflow** 中选择分支并运行。

| 工作流 | 用途 |
|--------|------|
| Quality Gate | Flutter 分析、单元与组件测试、Linux 包依赖契约、SDK 导出契约 |
| Plugin SDK and Runtime | SDK 示例与资源同步检查、Linux 插件集成测试、Windows 静态 WAMR 回归 |
| Debug Build (Manual) | 按 target 构建单个平台；ref 可指定源码分支/tag，留空使用所选分支的本次提交 |
| Build & Release | 全平台编译 → 独立打包 → 创建草稿 Release |
| Deploy FFmpeg++ documentation | 检查示例、构建帮助站并部署 GitHub Pages |

调试构建只取消同一平台、同一源码 ref 的上一次运行，不同分支可并行。发布构建保持串行，
开始编译前会拒绝指向其他提交的同名标签；新发布标签明确绑定本次构建的提交。
发布的编译/打包 job 继续分离，打包失败时可通过 **Re-run failed jobs** 复用编译产物。
调试 artifacts 保留 **7 天**，发布流程 artifacts 保留 **14 天**；Release 附件不受此保留期影响。
所有安装包和 tar.gz 已压缩，上传 artifacts 时不再重复压缩；缺少产物会直接报错。

CI 缓存约定：

- Flutter SDK 与 pub 依赖沿用版本锁定及分离缓存；显式 pub get 后的桌面编译/检查使用 --no-pub。
- Android FFmpeg 缓存严格匹配 NDK 和构建脚本，只保存安装前缀、FFmpeg/FFprobe 产物及源码归档，
  不保存解压树、对象目录和日志，也不跨构建脚本版本回退缓存。
- Android 后端按源码单独缓存动态库与源码摘要，后端改动无需复制整份 FFmpeg 缓存；
  原生构建成功即按需保存，精确命中时跳过保存，APK 打包失败后也可复用。
- macOS CMake 缓存绑定 Xcode、Clang、SDK、CMake、源码根与目标架构指纹；Windows 保留 MSVC/SDK 指纹保护。
- 本次缓存结构调整后 Android/macOS 首次运行需重新填充缓存。桌面编译限时 45–60 分钟，
  Android 为 90 分钟，打包为 20 分钟，发布上传为 15 分钟。

## Android 发布签名

Release workflow 要求 repository secrets：`ANDROID_KEYSTORE_BASE64`（正式 JKS/keystore 的单行 Base64）、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS` 和 `ANDROID_KEY_PASSWORD`。可在 Linux 用 `base64 -w0 <keystore>` 生成 Base64 值；四项任何一项缺失都会在 Android SDK/NDK 安装和构建前硬失败，不会生成/发布 debug 签名 APK。CI 临时解码到 `RUNNER_TEMP/ffmpegpp-release.jks`，只生成被 `.gitignore` 忽略的 `ffmpegpp_gui/android/key.properties`；成功或失败都会清理两者。签名输入使用 Java Properties 转义写入，不输出密钥内容。

本地正式签名时，把 `ffmpegpp_gui/android/key.properties.example` 复制为 `ffmpegpp_gui/android/key.properties` 并填写真实值。建议 keystore 放在 `ffmpegpp_gui/android/` 内（`.jks`/`.keystore` 已忽略）；`storeFile` 路径按 Gradle app 模块解析，可相对写为 `../ffmpegpp-release.jks`。不要提交 keystore 或 `key.properties`。本地/Debug APK 在没有该文件时仍可用 Gradle debug key 供测试，但不可作为发布或应用升级包。

## Linux 音频运行依赖

Linux 音频预览使用 `just_audio_media_kit` / libmpv，不依赖 Android/macOS 的
`just_audio` 原生实现。Ubuntu/Debian 构建机安装 `libmpv-dev`；运行机安装
`libmpv2`（Ubuntu 24.04 / 新版 Debian）或 `libmpv1`（Ubuntu 22.04）。
`.deb` 将 mpv 声明为 `Recommends: libmpv2 | libmpv1`：apt 安装会默认带上它，
而直接 `sudo dpkg -i` 不会因可选音频库缺失而阻止核心后端配置；缺库时音频预览
会提示安装对应包，视频/图像后端仍可启动。可移植 tar.gz 不携带系统媒体库，
使用该包时需自行安装对应运行依赖。系统音频服务/可用输出设备仍需正常工作。
Linux 工程禁用媒体依赖的静态 mimalloc 替换，保留系统分配器，也不额外下载
mimalloc 源码；这不是音频功能的必需依赖。x64 发布在 Ubuntu 22.04 构建并检查
该 ABI 基线；ARM64 使用 Ubuntu 24.04 构建和 ABI 基线。不能用新版系统编译的
二进制替代较旧的基线产物。两架构均检查最终包中后端的加载、依赖和 FFI 启动。

依赖声明回归检查：

```sh
python3 -m unittest discover -s build/linux -p 'test_*.py'
```

## 目录与路径配置

| 变量 | 默认值 | 说明 |
|------|--------|------|
| `FFMPEGPP_ROOT` | 仓库根（脚本自动推导） | 代码所在位置 |
| `FFMPEGPP_CACHE` | 与仓库同级的 `android-build/` | 构建缓存根（sdb2） |
| `JAVA_HOME` | sdb2 `apk_analysis/tools/jdk-21.0.2+13` | JDK |
| `ANDROID_HOME` | sdb2 `android-sdk` | Android SDK |
| `GRADLE_USER_HOME` | sdb2 `gradle-home` | Gradle 缓存（转 SSD 时用符号链接保持路径） |
| `PUB_CACHE` | 保留现有环境值，否则 sdb2 `dart-pub-cache` | pub 依赖缓存；`FFMPEGPP_PUB_CACHE` 可显式覆盖 |
| `FFMPEGPP_MAVEN_CENTRAL_MIRROR` | Google 托管的 Maven Central 镜像 | 可配置为可信的 HTTPS 镜像，同时保留官方仓库 |
| `FFMPEGPP_RETRY_MAX_ATTEMPTS` | `5` | Gradle 暂时性失败的总尝试次数，上限 10 |
| `FFMPEGPP_RETRY_BASE_DELAY` | `20` | 指数退避初值（秒），最多等待 180 秒 |
| `NDK_HOME` | sdb2 `reversing/tools/ndk/android-ndk-r26d` | 仅供 FFmpeg 与 C++ 后端交叉编译（Android NDK r26d；CI 使用 26.1.10909125） |

> Android 使用两个独立 NDK 版本：`NDK_HOME`（r26d/CI 26.1）编译 FFmpeg 与 `libffmpegpp.so`，
> Gradle 根据 `ffmpegpp_gui/android/app/build.gradle.kts` 的 `ndkVersion` 使用 NDK 28.2。
> 两者用途不同；不能把 28.2 与 26.1/r26d 缓存路径互换。
> x264 源码归档固定到提交并校验 SHA-256；静态库和已链接它的 FFmpeg 均记录来源标记。
> 从旧 CI 缓存恢复时，标记缺失或不符会触发重建，避免继续打包静态链接旧 x264 的 FFmpeg。
>
> 开发环境的 sdb2 容量为 20G。该环境中，Gradle 的
> `caches/9.1.0/{transforms,generated-gradle-jars}` 已迁移至
> `/media/lvbaoshigao/SSD/ffmpegpp-build-cache/`，并在
> `GRADLE_USER_HOME/caches/9.1.0/` 的原路径建立符号链接。此配置无需修改脚本，其他环境应按实际存储布局设置。

## 构建产物

| 平台 | 产物路径 |
|------|----------|
| Android APK | `ffmpegpp_gui/build/app/outputs/flutter-apk/app-release.apk`（arm64-v8a，内置 ffmpeg/ffprobe/后端） |
| Linux 桌面 | `ffmpegpp_gui/build/linux/x64/release/bundle/` |
| Windows 桌面 | `ffmpegpp_gui/build/windows/x64/runner/Release/` |

## 构建脚本验证（不编译应用）

```sh
python3 build/android/test_build_helpers.py BuildHelpers
```

```powershell
pwsh -NoProfile -File ./build/windows/test_build_backend.ps1
```

可选的 Gradle 复合构建验证仅运行临时工程的仓库检查任务。设置 `JAVA_HOME` 和
`FFMPEGPP_TEST_GRADLE` 后运行 `python3 build/android/test_build_helpers.py GradleRepositories`，
可检查主构建和 included build 在不同仓库模式下均优先使用镜像并保留插件门户。

## 注意事项

- Android 的 HTTP 429、暂时性网络故障、daemon 消失或资源不足按指数退避重试；
  编译/配置错误立即返回真实失败码，最后一次失败后不会再等待。
- Windows 后端缓存同时绑定编译器路径/版本、SDK、生成器与源码路径。runner
  更新 MSVC 后不会恢复另一工具链的对象；脚本还会检查旧 CMakeCache 并仅清理已识别的构建目录。
- 应保持 `org.gradle.configuration-cache` 相关属性不变，以避免构建失败。
- 桌面端更新机制与安装器不适用于移动端。Android 提供 H.264 / HEVC MediaCodec 编码选项，
  实际可用性取决于设备、FFmpeg 构建与参数。
