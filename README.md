# FFmpeg++ · Qt 桌面工作台

简体中文 | [English](README_EN.md)

在「项目」中导入视频、音频或图片，用节点图或快速配置编辑处理步骤，再通过队列批量运行。每份素材都可以单独保存处理方案，生成多个输出文件。

`qt-ui-port` 使用 Qt 6 Widgets 和 C++20，通过 C ABI 调用 C++17 后端。Flutter 版本位于 `main`，原生 Android 版本位于 `mobile_UI`。各页面的移植进度和执行限制见 [Qt 功能矩阵](qt_app/docs/parity-matrix.md)。

## 工作台与导航

- **自绘标题栏**　左上角的「文件」可添加素材、打开配置或导入 FPPX。「编辑」可搜索项目，「视图」可切换页面，「帮助」可检查更新。拖动标题栏空白处移动窗口，双击可最大化或还原。
- **设置**　工作台和节点编辑器右上角依次为最小化、最大化或还原、关闭和设置齿轮。点击齿轮打开独立设置窗口，可搜索主题、快捷键、草稿和运行环境等选项。点击「返回」或按 `Esc` 回到原窗口。
- **窄窗口下的设置**　AI、聊天、MCP 和扩展管理使用设置页的滚动条。切换分类后从顶部开始浏览。扩展管理中的来源选择框和操作按钮分行显示。
- **侧栏**　从左侧进入项目、节点编辑器、队列、配置库和日志。窄窗口自动切换为图标导航。可用侧栏底部按钮或「视图」菜单手动收起、展开导航，程序会记住手动选择。

## 从素材到输出文件

1. 在「项目」中点击「添加文件」或拖入本地视频、音频或图片。探测完成后点击素材，打开它的独立方案。
2. 在「节点编辑器」中连接源文件、处理节点和输出。单链流程也可切换到「快速配置」编辑步骤。点击「应用到当前图」后可以撤销。保存快速配置只保存配置本身。
3. 点击「校验流程」检查执行计划。确认参数和输出目录后点击「加入队列」。项目素材会先保存当前方案，保存失败时保留编辑内容。要批量处理，先为各素材保存方案，再到「项目」点击「全部加入队列」，查看已加入数量及跳过原因。
4. 在「队列」点击「全部开始」，或筛选并选中等待中的任务后点击「开始所选」。后者只调度当前可见且符合条件的选中项。可取消、重试或移除所选任务，单选已完成的任务可打开媒体文件或输出目录。程序正常退出会保留等待项，重新打开后需手动启动。

「全部停止」会取消等待项，并请求取消正在执行的任务。队列还没有整任务暂停和继续功能。当前执行器会拒绝多文件容器、逻辑门、逻辑块、控制连线、插件和未支持的节点或参数。编辑图、保存文档、校验、端口探测和路径预览都不会启动媒体处理。

## 编辑与恢复

节点编辑器在独立窗口中支持多个标签页。在「视图」中打开默认收起的节点库和属性面板，可将面板停靠、浮动或关闭。单击节点可预览，双击或拖到画布可添加。画布支持复制、粘贴、撤销、重做、全选与删除。输入文字时，快捷键优先作用于文本框。

独立图文档保存为 JSON。FPPX 用于交换方案，支持通过后端进行 AES-128/256 加解密。自动草稿与正式文档分开存放，重新打开同一对象时可选择恢复。使用「另存为」可保留原文件的草稿。容器按所选文件的顺序识别草稿。

「配置库」可管理命名模板、打开最近的图文档和导入 FPPX。模板会去除素材路径。AI 和 MCP 是可选功能，本地编辑和媒体处理可以离线使用。

## 本地构建

准备 CMake 3.21+、Ninja、C++20 编译器、Qt 6.8+（Core、Gui、Widgets、Test、Concurrent、Network）和 zlib 开发包。Linux 还需 Qt DBus、OpenGL 和 XKB 开发依赖。运行测试需要 Python 3、Node.js、支持 wasm32 的 Clang 和 `wasm-ld`。请把 FFmpeg 和 ffprobe 加入 `PATH`，供素材探测和媒体测试使用。

在目标操作系统的仓库根目录运行 [桌面构建脚本](build/build_desktop.sh)。脚本自动识别 Linux、Windows 或 macOS，默认按 Release 构建并启用 WASM 解释器，运行全部 CTest，安装到指定目录后检查后端连接和程序启动。Windows 请在已配置 MSVC 的 Git Bash 中运行。平台依赖和打包步骤见 [桌面构建指南](build/README.md)。

```sh
FFMPEGPP_DESKTOP_STAGE="$PWD/artifacts/qt-stage" bash build/build_desktop.sh
```

安装完成后，Linux 运行 `artifacts/qt-stage/bin/ffmpegpp_qt`，Windows 运行同目录下的 `ffmpegpp_qt.exe`，macOS 打开 `artifacts/qt-stage/FFmpeg++.app`。请保留整个安装目录或应用包，程序按相对路径加载后端与 Qt 插件。开发调试时可通过 `FFMPEGPP_LIB` 指定后端库。

### Linux 调试与测试

以下示例使用根 CMake 构建 Debug 版本，启用后端并关闭 WASM 解释器。启用解释器时请在新的构建目录中设置 `-DFFMPEGPP_ENABLE_PLUGINS=ON`。插件仍需在界面中启用并校验安装目录。

```sh
cmake -S . -B .qt-build/debug -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DFFMPEGPP_BUILD_BACKEND=ON -DFFMPEGPP_ENABLE_PLUGINS=OFF
cmake --build .qt-build/debug --parallel 2
ctest --test-dir .qt-build/debug --output-on-failure --no-tests=error
.qt-build/debug/qt_app/ffmpegpp_qt
```

CTest 使用离屏渲染。上述命令的回归截图默认位于 `.qt-build/debug/artifacts/qt/`。配置时可用 `FFMPEGPP_RESUME_ARTIFACTS` 和 `FFMPEGPP_T3_ARTIFACTS` 分别指定集成测试和窗口测试的输出目录。独立窗口测试入口见 [qt_app/tests](qt_app/tests/CMakeLists.txt)。

## GitHub Actions 与安装包

以下三个工作流均需手动触发。请在 Actions 中选择 `qt-ui-port` 分支。

| 工作流 | 用途 |
| --- | --- |
| [Quality Gate](.github/workflows/quality.yml) | 在 Ubuntu 22.04 和 24.04 上分别启用、关闭插件进行 Debug 构建和测试。 |
| [Desktop Build (Manual)](.github/workflows/debug-build.yml) | 选择 Windows x64、Linux x64、Linux ARM64 或 macOS。默认构建 Release，生成便携包和对应的 EXE、DEB 或 DMG 安装包，保留 7 天。 |
| [Build & Release](.github/workflows/build-release.yml) | 检查 `qt-<版本号>` 标签，构建四种目标的安装包并创建发布草稿。已有同名发布或草稿时停止。 |

各平台需要在对应系统上验证。Linux 会解包检查 DEB，Windows 和 macOS 分别使用随包部署的 Windows 和 Cocoa 平台插件检查启动。macOS 应用使用临时签名，发布前需另行处理正式签名与公证。

## 源码与文档

[客户端接口](qt_app/backend/API.md) 记录了后端请求与生命周期约定。产品手册也包含 Flutter 功能，Qt 的实际范围请参阅上方功能矩阵。

| 目录 | 内容 |
| --- | --- |
| [qt_app](qt_app/) | Qt 桌面应用及模块、自动回归 |
| [server_cpp](server_cpp/CMakeLists.txt) | 共享 C ABI 后端、FPPX、媒体与插件运行时 |
| [plugin_sdk](plugin_sdk/README.md) | 插件 Schema、示例和构建工具 |
| [docs](docs/index.md) | 中文产品手册与规则参考 |

项目原创部分及插件 SDK 采用 [MIT + No Capture 1.1](LICENSE)（`LicenseRef-MITNC-1.1`），属于源代码可用许可。第 2 节规定了适用对象、使用限制和例外。

本分支未打包 Flutter 的 Tabler SVG 图标集。独立第三方资源和依赖按各自许可证分发，适用范围及署名见[第三方声明](THIRD_PARTY_NOTICES.md)。
