# 构建 Android APK

本页面向 mobile_UI 分支的 Android/Kotlin 工程。首选入口是仓库根目录的 build/android/ 和 android/：先在 Linux x86_64 宿主交叉编译 FFmpeg、ffprobe 与 C++17 JNI 后端，再由 Gradle 将三个 arm64 原生文件装入 APK。本分支不使用旧 UI 工程的包管理或运行命令；main 分支的跨平台构建说明不适用于这里。

当前配置只支持 arm64-v8a，最低系统为 Android API 26（Android 8.0）。原生脚本使用 NDK 的 prebuilt/linux-x86_64 toolchain，因此本入口需要 Linux x86_64 宿主；不能直接当成 macOS 或 Windows 原生命令使用。x86_64 模拟器不能替代 arm64 真机验收。

## 1. 准备宿主工具和 Android SDK

准备 JDK 17 或更高版本、Android SDK 命令行工具、platform-tools、CMake、Make、pkg-config、Python 3、Git、curl、tar、gzip、bzip2、xz、unzip 和 binutils。Gradle Wrapper 已在 android/gradlew，不需要先安装系统 Gradle。

当前 Android 工程实际配置如下：

| 配置 | 当前值 |
| --- | --- |
| Gradle Wrapper | 8.14.3 |
| Android Gradle Plugin | 8.13.2 |
| Kotlin / Compose 插件 | 2.3.10 |
| Java / Kotlin 编译目标 | JVM 17 |
| compileSdk / targetSdk | 36 |
| minSdk | 26 |
| ABI | arm64-v8a |
| 应用版本 | versionName 6.0.0-beta3，versionCode 3 |

Ubuntu/Debian 宿主可按需要安装：

~~~sh
sudo apt update
sudo apt install build-essential cmake make pkg-config python3 git curl \
  tar gzip bzip2 xz-utils unzip binutils ninja-build
~~~

原生脚本会使用 /usr/bin/gcc 作为宿主编译器、/usr/bin/pkg-config 做依赖探测；这些路径应实际存在。它会下载并构建源码，不会从宿主系统 FFmpeg 包复制 Android 二进制。

### 显式设置路径

缓存放在空间充足、可写且路径不含空格的目录。FFMPEGPP_CACHE 默认是仓库内 android/build/codec；迁移到其他磁盘时显式设置即可：

~~~sh
export JAVA_HOME='/path/to/jdk-17-or-newer'
export ANDROID_HOME='/path/to/android-sdk'
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export FFMPEGPP_CACHE="$PWD/../ffmpegpp-android-build"
export GRADLE_USER_HOME="$FFMPEGPP_CACHE/gradle-home"
export NDK_HOME="$ANDROID_HOME/ndk/28.2.13676358"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/cmdline-tools/latest/bin:$ANDROID_HOME/platform-tools:$PATH"
mkdir -p "$FFMPEGPP_CACHE" "$GRADLE_USER_HOME"

java -version
cmake --version
make --version
~~~

### SDK、NDK 和 API

CI 使用的 SDK/NDK 安装项与脚本配置一致：

~~~sh
sdkmanager --install 'platforms;android-36' 'build-tools;35.0.0' \
  'platform-tools' 'ndk;28.2.13676358'
sdkmanager --licenses
~~~

| 配置 | 当前值 | 用途 |
| --- | --- | --- |
| 原生脚本 NDK_HOME | 28.2.13676358 | 交叉编译 FFmpeg、ffprobe 和 C++ 后端 |
| 原生 API 与应用 minSdk | 26 | Android linker 和最低系统版本 |
| 应用 compileSdk / targetSdk | 36 | Gradle 编译和目标行为 |
| ABI | arm64-v8a | APK 唯一打包架构 |

本分支没有旧 UI 构建所需的依赖解析、补丁或第二个 Gradle NDK；不要设置不存在的旧入口变量，也不要把 minSdk 误改成 36。

## 2. 交叉编译三个原生文件

从仓库根目录执行：

~~~sh
JOBS=2 bash build/android/build_ffmpeg.sh
~~~

JOBS 默认为 2，可按机器内存和 CPU 调整。脚本会准备 x264、x265、LAME、Opus、libwebp 和 FFmpeg n8.0，再构建启用插件宿主的 C++ 后端。源码归档、日志和构建目录在 FFMPEGPP_CACHE 中；后端会按源码摘要判断是否需要重编。

成功后可检查：

~~~sh
test -s "$FFMPEGPP_CACHE/dist/libffmpegpp.so"
test -s "$FFMPEGPP_CACHE/dist/libffmpeg.so"
test -s "$FFMPEGPP_CACHE/dist/libffprobe.so"
"$NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-readelf" \
  -lW "$FFMPEGPP_CACHE/dist/libffmpeg.so"
~~~

三个 test 应返回 0。两个工具文件的 ELF 程序解释器应为 /system/bin/linker64，且不应依赖设备不存在的 libc++_shared.so；FFmpeg 二进制还必须包含 h264_mediacodec，脚本会自动拒绝不符合条件的缓存产物。

| 缓存文件 | 实际形态 |
| --- | --- |
| dist/libffmpegpp.so | Kotlin JNI 加载的 C++17 共享库，启用插件运行时 |
| dist/libffmpeg.so | Android arm64 动态 PIE FFmpeg 可执行程序，以 .so 名称打包 |
| dist/libffprobe.so | Android arm64 动态 PIE ffprobe 可执行程序，以 .so 名称打包 |

后两个文件不是普通共享库，也不是可直接在 Linux 宿主运行的桌面 FFmpeg。Android 安装器会把它们解压到 nativeLibraryDir，Kotlin 运行时再直接执行它们。

## 3. 打包 APK

原生步骤成功后，从仓库根目录执行：

~~~sh
bash build/android/build_apk.sh release
~~~

开发调试包：

~~~sh
bash build/android/build_apk.sh debug
~~~

脚本检查 dist/，把三个文件同步到 android/app/src/main/jniLibs/arm64-v8a/，再从 android/ 调用 ./gradlew :app:assembleRelease 或 :app:assembleDebug。Gradle 失败由有限重试包装器处理；确定性的编译或配置错误不会伪装成成功。

Release 使用 R8 优化代码并移除未引用的代码和资源。Debug 关闭这两项精简操作，便于调试。最低支持的 Android 8.0 已能使用自适应启动图标，因此移除了五份按屏幕密度区分的旧版启动图标。资源保留规则指定保留 `ic_notification`，供通知服务按名称查找。

两种构建完成后，`build/android/build_apk.sh` 会打开生成的 APK，逐项检查以下内容。检查失败时脚本以非零状态退出。

- DEX 中包含 JNI 桥类的原名 `com.ffmpegpp.ffmpegpp_gui.NativeTransport`，资源表中有 `ic_notification`。
- 插件 SDK 的 `files.json` 和索引列出的各个文件与打包前的资源逐字节一致。
- 插件 SDK 许可证及随包分发的第三方声明和许可证非空，内容与打包前一致。
- `lib/arm64-v8a/` 下的 `libffmpegpp.so`、`libffmpeg.so` 和 `libffprobe.so` 均存在且非空。

检查通过后，脚本输出 APK 总字节数和所有 DEX 文件在包内占用的字节数。比较版本大小时，请使用同一构建类型和相同的原生文件。JNI 调用和实际处理仍需在 arm64 设备上验证。

也可使用 Android 组合入口：

~~~sh
bash build/build_all.sh android
~~~

组合入口会先执行原生脚本再打包；bash build/build_all.sh all 在本分支也是同一个 Android 流程，不会构建桌面端。

输出：

~~~text
android/app/build/outputs/apk/release/app-release.apk
android/app/build/outputs/apk/debug/app-debug.apk
~~~

版本来自 android/app/build.gradle.kts，当前为 versionName=6.0.0-beta3、versionCode=3。本地没有 android/key.properties 时，Release 任务回退到 debug key 并打印警告；这类 APK 不可视为正式发布包。

## 4. Kotlin 测试、原生测试和静态检查

本分支的 Kotlin 单元测试、Compose 测试和 lint 由 Gradle 执行：

~~~sh
cd android
./gradlew :app:testDebugUnitTest
./gradlew :app:lintDebug
~~~

通知协议的轻量 JVM 检查不需要生成 APK：

~~~sh
cd ..
bash tool/verify_android_notifications.sh --jvm
~~~

需要 C++ 后端测试时，CI 使用 Linux 宿主构建：

~~~sh
cmake -S server_cpp -B android/build/host -G Ninja \
  -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_HOST_JNI=ON
cmake --build android/build/host --parallel 2
ctest --test-dir android/build/host --output-on-failure
cd android
./gradlew -PnativeHostDir="$PWD/build/host" \
  :app:testDebugUnitTest :app:lintDebug
~~~

以上是验证命令，不是测试结果。构建、测试和真机验收必须记录实际退出码和日志，不得把文档中的命令当成已通过。

## 5. 在 arm64 设备验证

连接可用的 arm64 Android 设备，启用 USB 调试并授权：

~~~sh
adb devices
adb install -r android/app/build/outputs/apk/release/app-release.apk
~~~

安装后先确认应用启动、JNI 后端连接和内置工具自检，再用短素材检查文件选择、媒体探测、处理、输出访问、暂停/取消和后台任务。通知与厂商卡片是单独的验证项，见[Android 任务进度通知](./android-notifications.md)。构建通过、ELF 字符串存在或 APK 成功安装，都不能替代设备执行结果。

## 6. 正式签名

本地正式签名：

~~~sh
cp android/key.properties.example android/key.properties
~~~

填写 keyAlias、keyPassword、storeFile 和 storePassword。保存 keystore 和密码，不提交到仓库。正式 CI 还要求 ANDROID_KEYSTORE_BASE64、ANDROID_KEYSTORE_PASSWORD、ANDROID_KEY_ALIAS 和 ANDROID_KEY_PASSWORD 四项 secret；缺少时工作流应在构建前失败。

已安装版本使用不同签名时，adb install -r 可能拒绝覆盖；使用相同签名或专用测试设备，不要为了排错直接删除用户数据。

## 源码依据

[Android Gradle 配置](../../android/app/build.gradle.kts)、[Gradle 插件版本](../../android/build.gradle.kts)、[Gradle Wrapper](../../android/gradle/wrapper/gradle-wrapper.properties)、[环境变量](../../build/android/env.sh)、[FFmpeg 与后端交叉编译](../../build/android/build_ffmpeg.sh)、[APK 打包](../../build/android/build_apk.sh)、[签名模板](../../android/key.properties.example)、[Android 清单](../../android/app/src/main/AndroidManifest.xml)与[Android CI](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/.github/workflows/build-release.yml)。通知验证见[通知附录](./android-notifications.md)，构建失败时可参考[排障](./troubleshooting.md)。
