# FFmpeg++ Android 构建脚本

本目录集中管理 mobile_UI 分支的 Android/Kotlin 构建辅助脚本。Android 应用本体在 android/，使用 Jetpack Compose、Material 3、Gradle Kotlin DSL 和 JNI 后端；本分支不再提供旧 UI 工程或桌面端构建入口。main 分支的跨平台构建说明不适用于这里。

## 目录结构

~~~text
build/
├── build_all.sh                    # Android 原生依赖 + APK 的组合入口
└── android/
    ├── env.sh                      # 仓库、缓存、SDK 和 NDK 路径
    ├── build_ffmpeg.sh             # arm64 FFmpeg/ffprobe + C++ JNI 后端
    ├── build_apk.sh                # 同步 jniLibs 并调用 Gradle
    ├── gradle_retry.sh             # 仅对暂时性网络/daemon/资源错误重试
    └── write_keystore_properties.py # CI 签名属性写入辅助

android/
├── app/build.gradle.kts            # 应用配置、依赖、版本和签名
├── gradlew                         # Gradle Wrapper（8.14.3）
└── app/src/main/jniLibs/arm64-v8a/ # 三个 Android 原生产物的暂存位置
~~~

build_all.sh 当前只服务 Android：参数 android 和 all 都会依次执行原生编译与 APK 打包；没有参数时也执行同一流程。它不会构建桌面平台。

## 快速开始

在 Linux x86_64 宿主、仓库根目录执行。第一次构建需要网络、足够的磁盘空间和可写缓存：

~~~sh
# 分步执行，便于先检查 native dist
bash build/android/build_ffmpeg.sh
bash build/android/build_apk.sh release

# 或使用 Android 组合入口
bash build/build_all.sh android
~~~

build_ffmpeg.sh 会准备 arm64 的 x264、x265、LAME、Opus、libwebp 和 FFmpeg n8.0，并构建启用插件宿主的 libffmpegpp.so。它把三个文件放到缓存根的 dist/：libffmpegpp.so、libffmpeg.so、libffprobe.so。脚本会检查 Android linker、静态 C++ 运行时、MediaCodec 编码器和必要的二进制标识；失败时不会继续打包。

build_apk.sh 会检查 dist/，把文件复制到 android/app/src/main/jniLibs/arm64-v8a/，再调用 android/gradlew :app:assembleRelease。可传 debug 生成调试 APK：

~~~sh
bash build/android/build_apk.sh debug
~~~

Gradle 项目当前配置为 compileSdk/targetSdk 36、minSdk 26、Java/Kotlin JVM 17；Android Gradle Plugin 为 8.13.2，Kotlin 与 Compose 插件为 2.3.10，Gradle Wrapper 为 8.14.3。android/gradle.properties 将 Gradle JVM heap 限制为 1900m、worker 数设为 2；不要把这些配置当作已通过构建的证明。

## 版本、产物和测试

应用版本直接写在 android/app/build.gradle.kts：当前 versionName=6.0.0-beta3、versionCode=3。它不再从旧 UI 的包管理文件读取版本。

| 变体 | 输出 |
| --- | --- |
| Debug | android/app/build/outputs/apk/debug/app-debug.apk |
| Release | android/app/build/outputs/apk/release/app-release.apk |

Kotlin/JVM 单元测试和 Compose 测试由 Gradle 统一执行：

~~~sh
cd android
./gradlew :app:testDebugUnitTest
./gradlew :app:lintDebug
~~~

需要把 C++ 后端接入测试时，CI 使用以下宿主构建和 Gradle 参数；这会编译原生代码，不是轻量静态检查：

~~~sh
cmake -S server_cpp -B android/build/host -G Ninja \
  -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_HOST_JNI=ON
cmake --build android/build/host --parallel 2
ctest --test-dir android/build/host --output-on-failure
cd android
./gradlew -PnativeHostDir="$PWD/build/host" \
  :app:testDebugUnitTest :app:lintDebug
~~~

通知协议有独立的 Kotlin/JVM 检查入口：

~~~sh
bash tool/verify_android_notifications.sh --jvm
~~~

宿主机测试覆盖 JNI 调用。MediaCodec 硬件编码、后台任务和厂商通知还需要在 arm64 设备上验证。

## GitHub Actions

在 GitHub Actions 中打开对应工作流，点击 **Run workflow**，选择 `mobile_UI` 分支再运行。以下三个 Android 工作流沿用默认分支的文件名，推送代码不会自动触发构建。

| 工作流 | 作用 |
| --- | --- |
| debug-build.yml | 选择 `android`，`ref` 留空时构建所选提交，上传 arm64 debug APK |
| build-release.yml | 配置正式签名、编译并上传 arm64 release APK |
| quality.yml | 插件资源检查、C++ 测试、Android 单元测试和 lint |

Actions 的绿色结果只代表该次工作流的对应检查；不能把本地 debug key 或未验收的 APK 宣称为正式发布。

## Android 环境变量

build/android/env.sh 会从仓库根自动推导路径。需要迁移缓存时，显式设置变量比修改脚本更安全：

| 变量 | 默认值 | 说明 |
| --- | --- | --- |
| FFMPEGPP_ROOT | 自动推导的仓库根 | Kotlin Android 工程和后端源码位置 |
| FFMPEGPP_CACHE | android/build/codec | FFmpeg 源码、日志、prefix、dist 和后端构建缓存 |
| ANDROID_HOME | ANDROID_SDK_ROOT 或 $HOME/Android/Sdk | Android SDK |
| NDK_HOME | $ANDROID_HOME/ndk/28.2.13676358 | FFmpeg 与 C++ Android 交叉编译使用的唯一 NDK |
| GRADLE_USER_HOME | $HOME/.gradle | Gradle Wrapper 和依赖缓存 |
| JOBS | 2 | 原生 Make/CMake 并行度；按内存调整 |
| FFMPEGPP_RETRY_MAX_ATTEMPTS | 5 | Gradle 暂时性失败最大尝试次数，上限 10 |
| FFMPEGPP_RETRY_BASE_DELAY | 20 | 重试退避初值（秒），上限 180 |

原生脚本固定 Android API 26、ABI arm64-v8a 和 Linux x86_64 NDK toolchain 路径。因此不能在 macOS 或 Windows 原生宿主上直接按本入口交叉编译，也不能用 x86_64 模拟器替代 arm64 真机验收。

## Release 签名

正式 CI 需要 ANDROID_KEYSTORE_BASE64、ANDROID_KEYSTORE_PASSWORD、ANDROID_KEY_ALIAS 和 ANDROID_KEY_PASSWORD。CI 用 build/android/write_keystore_properties.py 写入临时的 android/key.properties，完成后清理 keystore 和属性文件。

本地正式签名：

~~~sh
cp android/key.properties.example android/key.properties
~~~

填写 keyAlias、keyPassword、storeFile 和 storePassword。android/key.properties 与 keystore 不要提交。没有该文件时，本地 Release 任务会回退到 debug key 并打印警告，仅适合测试。

## 文档边界

Android 入口和版本以 android/app/build.gradle.kts、android/settings.gradle.kts、android/gradle/wrapper/gradle-wrapper.properties 及本目录脚本为准。main 的跨平台/桌面构建文档不定义 mobile_UI 的命令；不要把旧 UI 目录、pub 依赖或 flutter-apk 输出路径带回本分支。
