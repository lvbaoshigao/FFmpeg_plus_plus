# FFmpeg++ · Qt 桌面工作台

简体中文 | [English](README_EN.md)

从首页进入「任务」，导入视频、音频或图片。每份素材都可以用节点图或快速配置单独保存处理方案，再通过队列批量运行，生成一个或多个输出文件。

`qt-ui-port` 使用 Qt 6 Widgets 和 C++20，通过 C ABI 调用 C++17 后端。Flutter 版本位于 `main`，原生 Android 版本位于 `mobile_UI`。各页面的移植进度和执行限制见 [Qt 功能矩阵](qt_app/docs/parity-matrix.md)。

## 工作台与导航

- **首页**　「任务」用于导入和处理媒体，「配置」打开配置库。「最近文件」列出最近使用的节点项目。点击「打开…」可选择其他 JSON 图文档。「关于」提供版本信息与致谢。
- **首页搜索**　点击标题栏中间的搜索框或按 `Ctrl+K`，可按文件名和关键词模糊搜索。输入 `/settings 节点` 查看相关设置，点击结果直接定位到对应面板。输入 `/recent 片头` 只查最近项目。输入 `/` 查看命令，按 `Tab` 补全，方向键选择，回车打开，`Esc` 退出搜索。
- **菜单字母键**　没有在输入文字或操作弹窗时，按菜单旁的字母即可展开，如 `F` 打开文件、`E` 打开编辑、`V` 打开视图。节点编辑器的「适应画布」默认使用 `Ctrl+0`。下拉框通过鼠标点击选项，滚动页面时不会改变选中值。
- **新建与打开**　「文件 → 新建 → 任务…」打开媒体选择器，导入后等待你启动。「文件 → 新建 → 项目」在独立节点编辑器中新建标签页。通过「文件 → 打开项目…」或「最近打开」打开已有项目时，会优先切换到已打开的标签页。
- **切换页面**　顶部的「任务」和「队列」可互相切换。点击左上角返回箭头或「视图 → 返回首页」回到首页。侧边栏默认隐藏，在「视图 → 显示侧边栏」中开启后可收起为图标。程序会记住选择，首页始终隐藏侧边栏。
- **设置与快捷键**　点击最小化左侧的齿轮，进入独立的「设置 → 快捷键」。选择页面，搜索操作或按键，点击键位框录入，保存后立即生效。支持清空、逐项恢复和重置本页。不同页面可复用组合键，例如首页按 Ctrl+N 新建项目，编辑器内按 Ctrl+N 新建标签。工作台导航键在各工作台页面共用。详见[键位表与作用范围](docs/reference/shortcuts.md)。
- **批量操作**　在任务页按 Ctrl+I 反选素材，包含筛选隐藏项。队列按 Ctrl+P 暂停或继续。空闲时可确认清空整个队列，保留源文件和输出文件。

## 从素材到输出文件

1. 在「任务」中点击导入图标或拖入本地媒体。探测完成后可按名称和类型筛选，按 `Ctrl+F` 搜索。
2. 在素材卡片上应用 JSON 节点文件，或点击「手动编辑」连接源文件、处理节点和输出。已有方案可点击「编辑节点」修改。要批量套用方案，进入「选择模式」，选中素材后点击「批量应用模板」，选择模板或节点文件。核对兼容性预览后点击「应用并保存」，这会替换兼容素材的原方案。
3. 单链流程可从卡片的「更多操作 → 快速配置」编辑。点击「保存媒体方案并入队」提交当前素材。「保存为模板」只保存可复用的配置。使用节点编辑器时，先「校验流程」并核对输出路径，再加入队列。
4. 点击卡片的播放按钮启动单项，或在任务页启动所选或全部符合条件的方案。只需入队时，使用「更多操作 → 添加到队列」或「编辑 → 全部加入队列」（`Ctrl+Shift+A`）。若有跳过项，根据提示保存更改、应用或放弃草稿，或重新检查源文件。

通用节点选「视频」后，可直接执行缩放、旋转翻转、色彩调整或锐化降噪。导入主线或旧版 Qt 的音频提取配置时，会保留片段范围。详见[音频提取](docs/nodes/video.md#提取音频)。

## 控制队列

- **任务详情**　双击任务，或选中一项按 Ctrl+D，查看步骤、输入和输出路径、文件大小、时间和错误。切换筛选条件后，已打开的窗口仍跟踪原任务。
- **启动所有**（`Ctrl+Shift+S`）会运行所有符合条件的等待项，包括暂停前未启动的其他任务。筛选后使用「开始所选」只启动当前可见且符合条件的选中项。
- **暂停所有**会停止派发新任务。正在运行的 FFmpeg 步骤会先完成，随后任务保留进度和中间文件，等待继续。若已是最后一步，任务会正常保存输出。「继续队列」仅恢复原批次。任务页的启动按钮也会随运行状态切换为暂停或继续。
- **全部停止**（`Ctrl+Shift+X`）会取消等待项，并请求取消正在执行的任务。可单独取消、重试或移除任务。选中一个已完成的任务可打开输出文件或目录。

暂停仅在本次会话生效。重启后需手动启动保留的等待项。上次被中断的任务请先检查输出再重试。

当前执行器会拒绝多文件容器、逻辑门、逻辑块、控制连线、插件节点和未支持的节点或参数。编辑图、保存文档、校验、端口探测和路径预览都不会启动媒体处理。

## 编辑与恢复

节点编辑器在独立窗口中支持多个标签页。按 Ctrl+Home 依次选中并居中显示当前标签页的源节点，保留原来的缩放比例。在「视图」中打开默认收起的节点库和属性面板，可将面板停靠、浮动或关闭。单击节点可预览，双击或拖到画布可添加。画布支持复制、粘贴、撤销、重做、全选与删除。输入文字时，快捷键优先作用于文本框。

独立图文档保存为 JSON。FPPX 用于交换方案，支持通过后端进行 AES-128/256 加解密。自动草稿与正式文档分开存放，重新打开同一对象时可选择恢复。使用「另存为」可保留原文件的草稿。容器按所选文件的顺序识别草稿。

「配置库」可管理命名模板、打开最近的图文档和导入 FPPX。模板会去除素材路径。选中模板按 F2 可原位改名，保留节点和参数。AI 和 MCP 是可选功能，本地编辑和媒体处理可以离线使用。

## 插件与软件源

在设置中勾选「启用插件系统」，再从工作台打开「视图 → 插件」。在「本地插件」中可搜索已安装项或导入 `.fppplugin` 文件。新安装的插件默认禁用，启用前请核对权限。启用后可在节点编辑器中使用通过校验的插件节点，队列暂不支持执行这些节点。

在「软件源」菜单中勾选一个或多个来源，进入「插件市场」点击「读取插件列表」联网获取索引。可添加 GitHub 仓库或通过 HTTPS 提供的 `repo.json`。右键可编辑或删除自定义源，默认源无法删除。市场支持按插件名、作者和标签搜索。下载前会检查已安装版本及宿主和 API 兼容性，详情见[插件接口](qt_app/plugins/API.md)。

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
