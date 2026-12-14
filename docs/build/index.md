# 从源码构建：Android 先准备什么

本页面向 mobile_UI 分支的 Android/Kotlin 开发者。当前分支的首选入口是 android/；构建链为 Kotlin/Jetpack Compose UI、C++17 JNI 后端，以及内置的 FFmpeg/ffprobe。main 分支保留跨平台产品与桌面端文档，不能把那些平台入口当成 mobile_UI 的构建要求。

本文按 Android Gradle 配置中的 versionName=6.0.0-beta3、versionCode=3 编写。文档列出的是工具、命令和验收方法，不表示某次构建或发布已经成功。

## 先理解要构建的三部分

| 部分 | 如何得到 | 负责什么 |
| --- | --- | --- |
| Kotlin Android 应用 | android/ 下的 Gradle Wrapper | Compose 界面、项目、配置、队列、设置、插件、AI、MCP 与通知 |
| C++17 原生后端 | build/android/build_ffmpeg.sh 调用 CMake | JNI 传输、媒体调用、FPPX 编解码和插件运行时 |
| FFmpeg 与 ffprobe | 同一脚本交叉编译并放入 jniLibs/arm64-v8a | 执行转码、分析媒体与生成预览 |

Android 的 APK 打包依赖前一步产生的三个文件；直接执行 Gradle 不会替你交叉编译 FFmpeg 或 C++ 后端。只有 APK 和三个原生文件都准备好，应用才具备完整的媒体处理能力。

## 1. 获取完整仓库

在准备存放源码的目录打开终端：

~~~sh
git clone https://github.com/lvbaoshigao/FFmpeg_plus_plus.git
cd FFmpeg_plus_plus
git status --short
~~~

本分支没有旧 UI 包管理文件作为 Android 入口。后文命令均从仓库根目录开始；进入 android/ 的命令会明确写出。

## 2. 检查基础工具

Android 交叉编译脚本要求 Linux x86_64 宿主和以下工具：

~~~sh
java -version
cmake --version
make --version
pkg-config --version
python3 --version
git --version
curl --version
~~~

| 构建目标 | 宿主与工具要求 |
| --- | --- |
| Android arm64-v8a | Linux x86_64、JDK 17+、Android SDK 命令行工具、platform-tools、platform 36、build-tools 35.0.0、NDK 28.2.13676358、CMake、Make、pkg-config、Python 3、curl、tar、gzip、bzip2、xz、unzip、binutils |

Android 工程的编译目标是 Java/Kotlin JVM 17，CI 使用 JDK 21；Gradle Wrapper 为 8.14.3，Android Gradle Plugin 为 8.13.2，Kotlin/Compose 插件为 2.3.10。工程 compileSdk/targetSdk 为 36，minSdk 为 26，ABI 只有 arm64-v8a。

安装 SDK/NDK：

~~~sh
sdkmanager --install 'platforms;android-36' 'build-tools;35.0.0' \
  'platform-tools' 'ndk;28.2.13676358'
sdkmanager --licenses
~~~

build/android/env.sh 默认使用 $HOME/Android/Sdk 和该 SDK 下的 NDK。若路径不同，请显式设置：

~~~sh
export ANDROID_HOME='/path/to/android-sdk'
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export JAVA_HOME='/path/to/jdk-17-or-newer'
export NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export FFMPEGPP_CACHE="$PWD/../ffmpegpp-android-build"
export GRADLE_USER_HOME="$FFMPEGPP_CACHE/gradle-home"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
~~~

缓存目录应可写、空间充足且路径不含空格。原生脚本将源码、prefix、日志和 dist/ 留在 FFMPEGPP_CACHE 中。

## 3. 构建 Android 原生产物

~~~sh
JOBS=2 bash build/android/build_ffmpeg.sh
~~~

脚本会准备 x264、x265、LAME、Opus、libwebp 和 FFmpeg n8.0，构建 libffmpegpp.so，并将三个产物放在 FFMPEGPP_CACHE/dist/。它会校验 /system/bin/linker64 程序解释器、不允许 libc++_shared.so 外部依赖，并检查 h264_mediacodec 字符串和插件后端符号。失败的产物不会进入 APK。

静态检查产物：

~~~sh
test -s "$FFMPEGPP_CACHE/dist/libffmpegpp.so"
test -s "$FFMPEGPP_CACHE/dist/libffmpeg.so"
test -s "$FFMPEGPP_CACHE/dist/libffprobe.so"
~~~

## 4. 打包与输出

~~~sh
bash build/android/build_apk.sh release
~~~

调试包：

~~~sh
bash build/android/build_apk.sh debug
~~~

脚本会同步 dist/ 到 android/app/src/main/jniLibs/arm64-v8a/，然后调用 android/gradlew :app:assembleRelease 或 :app:assembleDebug。组合入口等价于：

~~~sh
bash build/build_all.sh android
~~~

在本分支，build/build_all.sh all 也是 Android 原生编译加 APK 打包，不构建 Windows、Linux 或 macOS。

| 变体 | 主要产物 |
| --- | --- |
| Debug | android/app/build/outputs/apk/debug/app-debug.apk |
| Release | android/app/build/outputs/apk/release/app-release.apk |

## 5. 测试和设备验收

Kotlin/JVM、Compose 和 lint：

~~~sh
cd android
./gradlew :app:testDebugUnitTest
./gradlew :app:lintDebug
~~~

通知协议的独立检查：

~~~sh
cd ..
bash tool/verify_android_notifications.sh --jvm
~~~

C++ 后端和 JNI host 检查可按 CI 的最小流程执行：

~~~sh
cmake -S server_cpp -B android/build/host -G Ninja \
  -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_HOST_JNI=ON
cmake --build android/build/host --parallel 2
ctest --test-dir android/build/host --output-on-failure
cd android
./gradlew -PnativeHostDir="$PWD/build/host" \
  :app:testDebugUnitTest :app:lintDebug
~~~

设备验收：

~~~sh
adb devices
adb install -r android/app/build/outputs/apk/release/app-release.apk
~~~

真机应使用 arm64 Android 8.0+。检查应用启动、JNI 后端连接、文件导入、ffprobe 探测、短素材处理、输出访问、队列暂停/取消、后台通知和厂商界面。命令退出 0 只能证明该命令完成，不能替代真机结果或正式发布验收。

## 插件宿主

标准 Android 原生构建通过 CMake 使用 -DFFMPEGPP_ENABLE_PLUGINS=ON 和 -DANDROID_STL=c++_static，将插件运行时链接进 libffmpegpp.so。运行应用不需要另外安装宿主动态库；插件包和能力协商仍受应用设置与安全策略控制。

## 源码依据与分支边界

版本与依赖见 [Android Gradle 配置](../../android/app/build.gradle.kts)；插件和后端要求见 [后端 CMake](../../server_cpp/CMakeLists.txt) 与 [运行时 CMake](../../server_cpp/runtime/CMakeLists.txt)；组合行为见 [Android 构建脚本](../../build/android/build_apk.sh) 与 [统一入口](../../build/build_all.sh)；通知验证见 [通知附录](./android-notifications.md)。

本分支已删除旧 UI 目录及其强制入口说明。Windows、Linux、macOS 等跨平台文档应在 main 分支查阅；不要在 mobile_UI 复制旧 UI 目录、包管理依赖、桌面输出路径或旧 APK 输出路径。
