# Qt 桌面构建与打包

当前分支的桌面产品由仓库根 CMake 构建。Qt 应用、原样 C ABI 后端和模块回归共同配置；构建输出只写到 .qt-build/，不在 server_cpp/ 或 plugin_sdk/ 生成构建树。

```sh
build/build_desktop.sh linux   # 本机 Linux；Windows Git Bash / macOS 可省略平台自动选择
```

Windows CI 将 setup_msvc.ps1 核验的 x64 编译器传给 CMake，使用 x64-windows-static-md 的 zlib。插件 SDK 通过 CLANG 单独定位 LLVM 工具。

脚本本地默认 Release、插件 ON、全部 CTest（含共享后端回归）、最多两个编译进程，测试通过后安装到独立 staging。两个安装包构建工作流设置 FFMPEGPP_DESKTOP_TESTS=OFF，仅构建 ffmpegpp_qt 及其运行依赖，不编译测试程序，也不执行 CTest、媒体测试或程序启动检查。安装包格式与输出保持不变。独立的手动 Quality Gate 仍可按需运行。构建机需要 CMake 3.21+、Ninja、C++20、Qt 6.8.2 的 Widgets/Gui/Svg/Test/Concurrent/Network、Python、Node、支持 wasm32 的 Clang 和 wasm-ld。Linux 安装 clang、lld、ffmpeg/ffprobe、OpenSSL 开发包和 OpenGL/XKB 开发依赖。Windows 从已配置 MSVC 的 Git Bash 运行；Qt、LLVM 和 FFmpeg 工具目录应在 PATH。macOS 使用 Homebrew LLVM 及 FFmpeg，并通过 macdeployqt 组装、签名和验证 FFmpeg++.app。

| 环境变量 | 默认值或用途 |
| --- | --- |
| FFMPEGPP_DESKTOP_TESTS | 本地默认 ON，安装包构建工作流使用 OFF |
| FFMPEGPP_DESKTOP_BUILD_DIR | .qt-build/continue-desktop-平台 |
| FFMPEGPP_DESKTOP_STAGE | artifacts/qt-resume/continue-08701f64/integration/desktop-平台，完整安装前缀 |
| FFMPEGPP_DESKTOP_EVIDENCE | 同目录下 desktop-平台-tests，测试截图与图文档 |
| FFMPEGPP_BUILD_TYPE | Release；本机回归可显式设 Debug |
| FFMPEGPP_DESKTOP_PLUGINS | ON；可设 OFF 验证关闭构建 |
| FFMPEGPP_LINUX_ABI_BASELINE | host；仅验证当前宿主，不承诺旧发行版兼容 |

Linux 安装布局为 bin/ffmpegpp_qt、bin/qt.conf、lib/ffmpegpp/libffmpegpp.so 及递归 Qt 插件和依赖。检查器验证架构、依赖解析、真实 C ABI init/ready/ping 和 Qt 程序启动。需要 Ubuntu 兼容声明时使用 --baseline 22.04 或 24.04；不满足即失败。CI 的 x64 使用 Ubuntu 22.04，ARM64 使用 Ubuntu 24.04，保留原 ABI 门禁。

```sh
python3 build/linux/check_bundle.py --bundle /绝对路径/staging --arch x64 --baseline host --smoke
python3 build/linux/build_deb.py --bundle /绝对路径/staging --arch x64 \
  --version 6.0.0-beta3 --output /绝对路径/ffmpegplusplus.deb --icon make/FFmpeg++.png
dpkg-deb --extract /绝对路径/ffmpegplusplus.deb /绝对路径/extracted
python3 build/linux/check_bundle.py --bundle /绝对路径/extracted/opt/ffmpegplusplus --arch x64 --baseline host --smoke
```

.deb 保留完整安装相对路径，启动器调用 /opt/ffmpegplusplus/bin/ffmpegpp_qt。Windows staging 经 windeployqt 后包含 bin/ffmpegpp_qt.exe、后端 DLL 和 bin/platforms 等插件目录。Inno Setup 用 /DSourceRoot=绝对staging前缀，递归收录全部文件；不能只复制根级 DLL。macOS 的 DMG 包含经 macdeployqt 处理的 FFmpeg++.app。

三个活动桌面工作流都仅由 workflow_dispatch 手动触发：

- Quality Gate：Ubuntu 22.04/24.04 × Debug 插件 OFF/ON 矩阵，覆盖旧版 LLVM 14，执行根构建、全部 CTest 和脚本语法检查，只归档 CTest 日志。
- Desktop Build (Manual)：选择 Windows、Linux x64、Linux ARM64 或 macOS 及源码 ref，默认编译 Release，只生成 artifacts，保留 7 天。
- Build & Release：先核对标签对应提交，在同一作业内编译与打包，保留 14 天，最后创建绑定本次提交的草稿 Release。Qt 草稿使用独立的 `qt-<版本号>` 标签，例如 `qt-6.0.0-beta3`。安装包版本号保持不变。遇到同名发布、草稿或指向其他提交的标签会停止，避免覆盖已有版本。

修改工作流不会触发远程构建。本地 Linux 构建/安装检查不能替代 Windows、macOS 或 Linux ARM64 原生运行。当前本地交付及跨平台验证边界见本轮 integration 报告，正式 Release 由独立评审之后的安装任务生成。

build/android/、build/windows/ 旧后端辅助脚本、build_all.sh 的 all/android 分支和 make/payment-qr-model/ 是 main 的历史工具，继续原样保留。它们可能依赖已移除的 Flutter 目录，应在保留 Flutter 的 main 检出中使用；当前分支通过 build_desktop.sh 和根 CMake 构建 Qt，三个桌面工作流不调用移动 Flutter 工作。


## Qt 编译缓存

三个桌面工作流通过共享的 qt-compiler-cache 动作启用 sccache 0.23.0，缓存 C、C++ 和 Qt 自动生成代码的编译结果。Qt SDK 和 Windows FFmpeg 继续使用各自的依赖缓存。

手动安装包构建与发布构建使用同一缓存系列。系统、架构、Runner 镜像、Qt、编译器、Release/Debug 和插件开关不同会分开保存。快照后缀使用实际检出的提交，新提交先恢复同系列的最近快照，再按源码、头文件和编译参数判断每个对象能否复用。手动选择尚未包含缓存动作的旧版本时，自动跳过缓存步骤。

仅保存 runner 临时目录中的编译缓存，对象缓存限额为 512 MiB。不保存 CMake 构建树、安装暂存目录或软件安装包。不同提交可能留下多个快照，由 Actions 的仓库缓存策略管理。缓存下载、工具安装或服务连接失败时继续使用本机编译器。任务结束时在 Actions 日志和摘要中展示 sccache 命中率与耗时统计。

首次构建需要填充缓存。后续命中时，Ninja 仍会列出编译步骤，编译器启动器会返回缓存对象。最终链接、部署和安装包压缩仍会执行。并行编译上限继续保持两个进程，安装包工作流继续跳过测试。Windows CI 的 Debug 配置使用各对象内嵌调试信息，Release 不额外生成调试信息。


## Windows 随包媒体工具

Qt 分支的 Windows 工作流通过 MSYS2 UCRT64 从固定源码归档编译 FFmpeg 8.0.2，包含 H.264、HEVC、MP3、Opus 与 AAC 编码。缓存键包含构建脚本、验收脚本及完整工具链包版本。命中缓存时仍验证文件摘要。FFMPEGPP_DESKTOP_TESTS=ON 时额外运行编码、探测、裁切和缩放测试，安装包构建工作流跳过这些执行测试。源码下载缓存与编译产物缓存分开保存，界面代码变化无需重编媒体工具。

为控制体积，构建使用共享 FFmpeg DLL、体积优化及符号剥离，不包含 ffplay、开发头文件、导入库与中间对象。媒体运行库目录设有 180 MiB 的体积检查，源码归档和许可单独统计。安装包保留对应源码和第三方许可。本地启用测试时，会在去掉构建机工具路径后检查随包程序能否启动。

安装包文件名统一使用 ffmpegplusplus 前缀。Debian 包名、桌面文件和图标名称也使用 ffmpegplusplus，保留 ffmpegpp 命令作为兼容入口。应用显示名称继续使用 FFmpeg++。


## 桌面体积与运行时内存

Release 与 MinSizeRel 默认启用函数和数据分节及链接时未使用节移除。Debug 和 RelWithDebInfo 保留原有配置。可通过 CMake 的 FFMPEGPP_OPTIMIZE_DESKTOP_RELEASE=OFF 对照验证。此选项保留插件、编码、语言、字体与安全校验功能。

安装后由 desktop_payload.py 检查开发产物、统计真实文件载荷并输出体积报告。符号链接单独计数。Linux Release 只剥离 staging 副本中的非必要 ELF 符号，源码与许可保持原样。Windows 与 macOS 使用部署工具生成运行库布局，启用测试时执行 TLS、后端及启动检查。Debian 使用 xz 级别 6，控制压缩内存和构建时间。

Linux 安装包显式部署 Qt OpenSSL TLS 插件及 OpenSSL 库。构建阶段缺少必要插件即失败，本地安装验收执行 --network-check。Windows 显式部署 Qt Schannel 后端并使用系统证书库。此检查验证 TLS 后端可加载，实际软件源连通性还取决于网络、代理及证书信任。

页面按需创建，快速模式参数编辑器在首次进入时创建，保留最近使用的少量辅助页面。停止导航 30 秒后清理非当前页面，关闭的设置窗口也可回收。未保存设置、凭据操作和正在处理的媒体任务继续保留。返回页面时重新创建控件并读取已保存状态。正在编辑的节点文档和任务队列保持有效。

媒体缩略图按解码后字节数限制为 4 MiB，隐藏页面后清空。隐藏或销毁页面会取消后台预览帧任务，取消不在界面线程等待子进程。动画画面只在短暂过渡中缓存，结束、隐藏、尺寸变化或用户操作后释放。设置侧边栏仅在实际布局参数变化时重新设置样式。

回归覆盖页面反复创建和销毁、未保存草稿保护、缩略图缓存清空、动画资源释放、键盘菜单操作以及多语言布局。对象释放后的进程 RSS 可能由分配器保留供后续复用，验收同时检查对象生命周期和实际内存变化。
