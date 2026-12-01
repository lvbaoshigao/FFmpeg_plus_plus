---
search: false
---

# 代码清理与实现审查（2026-11-29）

::: info 历史维护记录
本文保留当次工作区的改动说明与验证结果，不是当前发布版本的验收清单。原记录包含当时未提交修改，后续实现和验证数量可能已经变化。当前使用方式见[用户指南](../guide/introduction.md)，发布与未发布边界见[版本与迁移](../reference/versions.md)；不要据本文的本机测试结果推断所有平台已经通过。
:::

本轮覆盖 Flutter 自有源码、C++ 后端、插件 SDK、自有平台代码和构建脚本。检查结合调用关系、静态分析、行为回归与真实 FFmpeg/FFI 执行；第三方依赖和生成产物不作为机械删除对象。工作区已有的崩溃报告、更新设置和界面修改继续保留。

## 删除和性能修复

- [AppState](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart)：删除仅原样返回参数的 `_ensureReadableForProbe` 异步包装及多余等待，将容器追加的注册与提交放在首次等待/通知之前，修复并发丢失条目和移除期间的索引异常；移除媒体后释放对应探测错误记录，忽略已移除媒体的延迟探测结果。
- [Linux runner](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/linux/runner/my_application.cc)：删除永远为假的系统标题栏分支及无用 X11 依赖，释放重复接收命令行时的参数内存。
- [Android FFmpeg 构建脚本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/build_ffmpeg.sh)与 [Gradle 仓库配置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/gradle-repositories.init.gradle)：删除未使用变量/导入。
- [执行图](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart)：每次公开操作建立节点、数据边、控制边和逻辑块索引，替代遍历中反复扫描整图；可达性和环检测改为迭代实现。索引随每次操作重建，适配编辑器原地修改图的行为。回归验证 12,000 个处理节点长链、深环路、输出顺序以及修改后再次解析；300 个节点的旧实现产生 92,108 次源列表读取，修复后通过线性扫描次数约束。
- [媒体处理器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/handlers.cpp)、[转码构建器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/transcoder.cpp)和 [字幕构建器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/subtitle.cpp)：普通转码/字幕由两次、纯音频由三次 ffprobe 降为一次，复用媒体类型、像素格式和时长，同时保留初始进度信息及失败后的 FFmpeg 时长解析。
- [FPPX 导出](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx2.cpp)：明文导出移动载荷缓冲，加密直接写目标缓冲，消除一份完整明文大小的复制。
- [PBKDF2](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_crypto.cpp)：超过 SHA-256 块大小的密码仅预哈希一次。保持文件格式、迭代数和密钥输出；增加 Python hashlib 对照向量，覆盖 64/65 字节边界、内嵌 NUL、多输出块和 UTF-8。64 KiB 密码、2,000 次迭代、64 字节输出的独立 `g++ -O2` 基准为 955.165 ms → 5.395 ms；该数据描述长密码合成场景，不代表所有密码的加速比例。

## 正确性和生命周期修复

- [媒体列表处理](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/handlers.cpp)：concat/图片序列的本地相对路径转成调用目录的绝对路径，并正确引用目录中的单引号。真实回归覆盖带空格和单引号的目录。
- [图片序列](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/handlers.cpp)：为图片输入设置实际帧率时间基，删除多余末帧。3 张图、30 fps 原输出 4 帧/25 fps/0.16 秒，修复后为 3 帧/30 fps/0.1 秒；真实回归覆盖 2、30、60 和 30000/1001 fps 的帧数、时长和时间戳。
- [FPPX 图校验](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_validate.cpp)：拒绝逻辑门发出的非法数据边，保留合法控制边；覆盖 v2 和 legacy 导出。
- [SDK 自测宿主](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/self_test.mjs)：请求读取缓冲不足时返回与原生 ABI 一致的 `-2`，保留重试能力；[GUI 内置副本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/assets/plugin_sdk/tools__self_test.mjs)同步相同修复。
- [WAMR 构建配置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/runtime/CMakeLists.txt)：UBSan 复现 fast interpreter 向未对齐地址写入 `void*`，以及共享解释器栈帧尺寸仅按 4 字节对齐。通过上游支持的 `WASM_CPU_SUPPORTS_UNALIGNED_ADDR_ACCESS=0` 选择安全读写路径，在构建私有的 core/build-scripts 镜像中将帧大小按 `sizeof(uintptr_t)` 对齐，并将标签重写的打包整数写入改为安全访问。补丁校验预期源片段及匹配数，源漂移时报错，未修改共享缓存；生产和测试使用相同配置并保留 fast interpreter。
- [AI 历史记录](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/ai_chat_history.dart)：等待前冻结嵌套消息内容，按调用顺序串行保存/删除/清空，使用唯一会话名、临时文件和 Windows 备份名；修复并发覆盖失败、同毫秒会话重名、删除后复活以及前缀目录/路径越界删除。已有历史格式和诊断数据兼容行为保留。
- [配置持久化](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/config_service.dart)：设置、配置库、任务历史采用同文件系统临时写入后替换；中断写入保留旧文件；防抖保存捕获 I/O 错误，保留错误/待保存状态供重试，避免未处理异步异常。
- [公共步骤编辑状态](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/editor_kit.dart)：卸载时取消待提交 Timer。
- [音频预览](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/extract_audio_step_editor.dart)：播放过程中及时显示停止按钮，防止卸载/切换模式后才创建或启动播放器，释放旧订阅和播放器。
- [剪辑预览](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/clip_step_editor.dart)和 [抽帧预览](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/frame_step_editor.dart)：新请求立即使旧请求失效，避免过期帧覆盖；失败后清理 loading 状态，允许重试。
- [独立面板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/multi_window.dart)：合并同一面板的并发创建，在关闭单面板/编辑器时使未完成的创建失效，关闭延迟返回的窗口，避免幽灵窗口。
- [AI 传输](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/ai_stream_client.dart)和 [调用入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/pipeline_editor_page.dart)：将当前提供商的 HTTP(S) 代理用于流式聊天及 SDK 的非流式请求/标题生成；通过本机代理和不可解析目标域名验证请求确实经过代理，并保留自定义鉴权头。Dio 从已有传递依赖声明为直接依赖，版本未升级。
- [系统监控](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/system_monitor.dart)：Windows `MEMORYSTATUSEX` 恢复官方 64 字节布局和字段类型；macOS 独立解析 used/unused 的 K/M/G/T 单位，例如 12G used + 512M unused 正确得到 12.5 GiB。

## 平台与构建修复

- [Android 桥接](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/MainActivity.kt)：切回默认刷新率时复位 display mode；GPU 型号探测的空结果也缓存，避免每次采样重建 EGL 上下文。
- [Android 构建配置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/android/app/build.gradle.kts)：关闭读取 keystore 配置的文件流。
- [Linux launcher](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/linux/runner/ffmpegpp_launcher.sh.in)：未设置/空 `XDG_DATA_DIRS` 时保留标准系统目录，路径解析失败时退出，保持带空格和中文的参数。
- [Windows 拖放](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/windows/runner/flutter_window.cpp)：向 `DragQueryFileW` 传入 `HDROP` 句柄，避免将锁定后的内存指针误当句柄。
- [Windows 入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/windows/runner/main.cpp)：正确处理 `GetMessage == -1`；正常/错误/创建失败路径均先释放窗口/OLE 资源，再平衡成功的 COM 初始化。既有崩溃记录入口保留。
- [桌面构建](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_desktop.sh)：macOS 使用 `sysctl -n hw.ncpu` 获取并行度。
- [总构建入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/build_all.sh)：通过 bash 调用仓库内没有可执行位的子脚本。
- [APK 构建](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/build/android/build_apk.sh)：修正低磁盘提示里的 awk 引号，使容量显示可以执行。
- [忽略规则](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.gitignore)：显式放行 Linux 构建 Python 源码，避免已有 ABI 检查脚本被忽略后随 CI checkout 丢失。

## 验证记录

- 普通 C++ 完整构建成功，CTest 14/14 通过；包含真实媒体、FPPX、WAMR、进程/资源/压力检查。
- SDK Python 全套共 40 项：初次 39 项通过、1 项原生 WAMR 重放跳过；补充启用原生重放后相关 11 项全部通过，原跳过项完成验证；SDK 内置资源检查 23 项一致。最终 WAMR 修复后再次运行这 11 项全部通过。
- Flutter 完整套件 1,516 项通过、1 项 Windows 原生 API 用例在 Linux 跳过；已启用本机 FFmpeg、原生 FPPX/AES、WAMR 插件和 native-process 集成。最终原生运行时替换后，消费者目标套件 42 项通过（1 项未设置库路径跳过），随后显式设置库路径补跑后端启动/环境/重启用例通过，另真实 FFI trace 用例通过。
- GCC ASan/UBSan 初次完整检查暴露 WAMR 对齐缺陷；修复后受运行时影响的 6 项全部通过，独立的 FPPX 等其余检查此前均已通过。没有关闭 UBSan 对齐检查；插件测试仅使用下述真实栈兼容条件。普通构建受最终运行时变更影响的 7 项也全部复测通过。
- 最终 `dart analyze --format machine lib test` 退出码 0，无 error/warning；仍有 SDK 的 material.dart 弃用和既有风格 info。
- 构建助手完整 13 项：12 项通过、1 项 Gradle composite fixture 因未配置 Gradle 环境跳过；额外模拟 2 GiB 低磁盘路径通过。Linux ABI 检查脚本单测 4 项通过。
- Linux runner 使用真实 Flutter、desktop_multi_window、GTK/GLib 头文件，通过 `g++ -std=c++14 -Wall -Werror -fsyntax-only`；所有自有 Bash 脚本及 launcher 的 shell 语法检查通过。
- Windows 当前入口函数体使用 C++ API mock 验证 13 个 COM/窗口/消息循环生命周期场景全部通过；macOS 构建使用模拟工具验证 CPU 并行数和后端入包。

## 保留项与验证边界

Windows 外部 C ABI 宿主必须在 `FreeLibrary` 前调用 `ffmpegpp_shutdown`。当前 GUI 正常关闭路径符合此顺序，也未显式卸载后端。若外部宿主带活线程直接卸载，现有 DllMain 兜底仍可能与 loader lock 死锁；本轮修正 [相关注释](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/dll_main.cpp)，未在缺少 Windows 运行验证的条件下引入新的卸载协议。

当前环境为 Linux。Windows COM/Flutter 集成、macOS 实机和 Android SDK/设备构建仍需相应平台验证；跨平台纯逻辑、FFI 布局、脚本行为和语法检查不能替代实机运行。

Sanitizer 的插件运行用例设置 `detect_stack_use_after_return=0`：WAMR 的原生栈保护比较局部变量地址与真实 pthread 栈边界，ASan fake stack 会让这个比较误报栈溢出。该单一测试条件不关闭 ASan 堆/栈越界、泄漏检查或 UBSan 对齐检查；其余用例保持默认检测。
