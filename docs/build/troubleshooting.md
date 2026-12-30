# 构建产物与常见错误

本页适用于 qt-ui-port，与 [Windows](./windows.md)、[Linux](./linux.md)、[macOS](./macos.md)教程配合使用。先记录首个具体错误，再区分编译、部署、应用启动和媒体任务各阶段。

## 核对实际产物

以下按教程使用的 artifacts/qt-stage 安装前缀列出。脚本默认前缀可通过 FFMPEGPP_DESKTOP_STAGE 修改。

| 平台 | 应用 | 后端与插件 |
| --- | --- | --- |
| Linux | bin/ffmpegpp_qt | lib/ffmpegpp/libffmpegpp.so，Qt 插件位于 lib/ffmpegpp/qt/plugins |
| Windows | bin/ffmpegpp_qt.exe | bin 下的后端与 Qt DLL，platforms、tls 等插件子目录 |
| macOS | FFmpeg++.app/Contents/MacOS/ffmpegpp_qt | Contents/Frameworks 中的后端和 Qt 依赖，Contents/PlugIns 中的平台插件 |

保持完整安装前缀或应用包。Linux、macOS 运行媒体任务需要有效的 FFmpeg 和 ffprobe，Windows Actions 安装包携带源码编译的媒体工具。本地自建 Windows 产物是否随包包含工具，取决于是否设置 FFMPEGPP_BUNDLED_MEDIA。

## 基础检查

```sh
git branch --show-current
git rev-parse HEAD
cmake --version
ninja --version
qmake -query QT_VERSION
ffmpeg -version
ffprobe -version
```

确认源码分支为 qt-ui-port、Qt 不低于 6.8，qmake 与部署工具指向同一 SDK。应用若设置了工具绝对路径，使用那份文件重跑 -version。

Linux 可显式检查安装目录。

```sh
python3 build/linux/check_bundle.py \
  --bundle artifacts/qt-stage --arch x64 --baseline host --smoke
artifacts/qt-stage/bin/ffmpegpp_qt --network-check
artifacts/qt-stage/bin/ffmpegpp_qt --backend-check
```

ARM64 使用 --arch arm64。检查器要求宿主可以运行目标架构。--network-check 验证 TLS 后端可加载，不请求实际软件源。HTTP 401 表示认证失败，HTTP 404 需核对仓库、标签、权限和资源路径，与 TLS 初始化失败分别排查。

## 常见错误

| 症状 | 检查与处理 |
| --- | --- |
| 找不到 Qt6 或 Qt 版本过低 | 检查 qmake、CMAKE_PREFIX_PATH 和选用的 Qt SDK，安装所需模块 |
| 找不到 zlib、OpenSSL 或 OpenGL/XKB | 安装目标平台开发依赖，Windows 核对 vcpkg triplet 与工具链参数 |
| Windows 找不到 cl、SDK 或 vswhere | 安装 Visual Studio C++ 组件，在同一 PowerShell 终端调用 setup_msvc.ps1 后启动 Git Bash |
| CMake 生成器、架构或工具链冲突 | 使用新的独立构建目录，不复用其他平台或编译器的 CMakeCache.txt |
| WASM 夹具编译失败 | 检查支持 wasm32 的 Clang 与 wasm-ld，Windows 核对 CLANG 指向 LLVM |
| WAMR 下载、摘要或补丁失败 | 核对网络和固定源码版本，离线源码覆盖必须匹配固定提交，见[插件宿主准备](./index.md#wasm-插件宿主是否需要额外安装) |
| Linux ABI 或 GLIBC 不兼容 | 在所需基线重建，CI x64 使用 Ubuntu 22.04，ARM64 使用 24.04 |
| Linux 无法创建图形窗口 | 检查桌面会话、DISPLAY、D-Bus、XCB 依赖和显卡驱动，离屏测试通过不能证明桌面显示可用 |
| Debian 菜单不显示图标 | 核对已安装的 ffmpegplusplus.desktop、hicolor 与 pixmaps 图标，使用当前打包脚本和 --icon 参数 |
| macOS incompatible architecture | 检查应用、后端和插件架构一致 |
| macOS code signature invalid | 部署或精简后重新执行合适的签名，正式分发还需公证和目标机检查 |
| 应用启动但后端未连接 | 核对上表中的相对路径、动态依赖、架构和修改时间，开发时可用 FFMPEGPP_LIB 显式指定后端 |
| No functional TLS backend was found | 确认安装目录含 Qt TLS 插件及所需库，Linux 使用 OpenSSL，Windows 使用 Schannel，部署检查缺文件应立即失败 |
| 软件源列表可读但安装失败 | 查看请求日志中的具体端点，核对插件发布、固定提交和安装文件，GitHub 源回退使用 Contents API |
| HTTP 401 或 403 | 核对令牌有效性、仓库权限和速率限制，不要将目录源凭据自动用于其他仓库 |
| 探测、预览或处理失败 | 检查实际 ffmpeg/ffprobe、执行权限、素材与输出路径、编码器和滤镜 |
| 入队后没有运行 | 添加到队列等待手动启动，在队列中选择开始操作 |

## Actions 与缓存排障

Desktop Build (Manual) 和 Build & Release 构建 Release，仅上传安装器。它们关闭测试程序编译、CTest、媒体执行与应用启动检查，成功状态不能代替目标平台运行验收。Quality Gate 单独进行 Linux Debug 插件 ON/OFF 回归。

sccache 首次构建需要填充缓存。Ninja 仍显示编译步骤，是否复用以日志和摘要中的命中统计为准。链接、部署、安装器压缩仍会消耗时间。

只有兼容系列能复用缓存，系统、架构、Runner 镜像、Qt、编译器、构建配置和插件开关变化都会分开。快照使用实际检出的 HEAD，对象缓存上限 512 MiB。缓存工具或服务失败会回退到正常编译。Windows 媒体工具另有源码和运行库缓存，检查对应步骤的摘要验证与工具链标识。

## 清理与反馈

仓库 build 目录存放脚本，不要整目录删除。确认后只清理具体 .qt-build 子目录、缓存或 staging。更换工具链时保留源码与未提交改动，使用新构建目录。

报告问题时附上系统与架构、源码提交、Qt 与编译器版本、执行目录、完整命令、首个错误及附近日志。运行问题另附后端与媒体工具路径、短素材步骤和结果。隐藏令牌、密钥、代理凭据与私密路径。

旧 Flutter 路径与 Android 构建问题应在 main 上核对，原生 Android 见 mobile_UI。保留的 [Android 教程](./android.md)与[通知附录](./android-notifications.md)仅描述 main 的历史流程。
