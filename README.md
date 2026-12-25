# FFmpeg++ · Qt 桌面工作台

`qt-ui-port` 使用 Qt 6 Widgets 和 C++20 构建桌面应用，通过 C ABI 调用 C++17 后端。你可以导入本地素材，使用节点或快速配置编排处理步骤，再通过队列运行支持的单源任务。

简体中文 | [English](README_EN.md)

Flutter 和移动端代码保留在 `main`。本分支的 [功能矩阵](qt_app/docs/parity-matrix.md) 说明了各页面的迁移进度、执行限制和回归入口。[客户端接口](qt_app/backend/API.md) 记录后端请求与生命周期约定。

## 构建与运行

准备 CMake 3.21+、Ninja、支持 C++20 的编译器、Qt 6.8+（Core、Gui、Widgets、Test、Concurrent、Network）和 zlib 开发包。Linux 还需 Qt DBus、OpenGL 和 XKB 开发依赖。默认回归测试还需要 Python 3、Node.js、支持 wasm32 的 Clang 和 wasm-ld（Linux 安装 clang 与 lld，macOS 使用 Homebrew LLVM）。后端自带所需格式依赖，媒体探测与真实媒体回归仍需要 PATH 中可用的 FFmpeg/ffprobe。插件解释器通过既有后端构建选项开启，默认关闭。

```sh
cmake -S . -B .qt-build/continue-integration-off -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DFFMPEGPP_BUILD_BACKEND=ON -DFFMPEGPP_ENABLE_PLUGINS=OFF
cmake --build .qt-build/continue-integration-off --parallel 2
ctest --test-dir .qt-build/continue-integration-off --output-on-failure
.qt-build/continue-integration-off/qt_app/ffmpegpp_qt
```

无显示设备时使用 QT_QPA_PLATFORM=offscreen。根 CTest 自动提供非空测试应用路径、真实后端路径和截图目录。截图默认写到构建目录内的 artifacts/qt；独立验证/评审可在配置时分别设置 -DFFMPEGPP_RESUME_ARTIFACTS=/绝对路径 和 -DFFMPEGPP_T3_ARTIFACTS=/绝对路径/shell，避免覆盖证据。原独立 shell 测试入口仍可使用：

```sh
cmake -S qt_app/tests -B .qt-build/continue-shell -G Ninja
cmake --build .qt-build/continue-shell --parallel 2
ctest --test-dir .qt-build/continue-shell --output-on-failure
```

需要本地 WASM 插件时另用 .qt-build/continue-integration-on 并设置 -DFFMPEGPP_ENABLE_PLUGINS=ON；UI 默认不启用插件，通过插件菜单选择已有安装根目录并校验。库、属性和连线共用当前已验证目录的精确 plugin/node ID、版本和 schema；停用会立即撤销编辑与连线资格。保存的插件显示快照不提供授权。

## 安装

```sh
cmake --install .qt-build/continue-integration-off --prefix "$PWD/artifacts/qt-resume/install-debug"
QT_QPA_PLATFORM=offscreen artifacts/qt-resume/install-debug/bin/ffmpegpp_qt --backend-check
```

[桌面构建脚本与打包说明](build/README.md) 提供 Linux/Windows/macOS 的统一根 CMake 入口、Linux .deb 和完整 Qt staging 布局。build/android/、旧 build_all.sh 的 all/android 分支及 make/payment 工具属于 main 的历史工具，当前 Qt 工作流不调用它们。

安装规则包含 Qt 可执行文件、原样构建的后端共享库；Linux 同时收集必要运行库与 xcb/offscreen 平台插件。应用按自身安装位置查找后端，不依赖源码目录或手工复制库。FFMPEGPP_LIB 可显式指定后端用于开发与测试。跨操作系统的安装结果需要在目标平台独立验证。

## 从素材到输出文件

1. 在「项目」中点击「添加文件」或拖入本地视频、音频或图片。探测完成后点击素材，打开它的独立方案。
2. 在「节点编辑器」中连接源文件、处理节点和输出。单链流程也可切换到「快速配置」编辑步骤。点击「应用到当前图」后可以撤销。保存快速配置只保存配置本身。
3. 点击「校验流程」检查执行计划。确认参数和输出目录后点击「加入队列」。项目素材会先保存当前方案，保存失败时保留编辑内容。要批量处理，先为各素材保存方案，再到「项目」点击「全部加入队列」，查看已加入数量及跳过原因。
4. 在「队列」点击「全部开始」，或筛选并选中等待中的任务后点击「开始所选」。后者只调度当前可见且符合条件的选中项。可取消、重试或移除所选任务，单选已完成的任务可打开媒体文件或输出目录。程序正常退出会保留等待项，重新打开后需手动启动。

「全部停止」会取消等待项，并请求取消正在执行的任务。队列还没有整任务暂停和继续功能。一个源可以有多个输出，当前执行器会拒绝多文件容器、逻辑门、逻辑块、控制连线、插件和未支持的节点或参数。编辑图、保存文档、校验、端口探测和路径预览都不会启动媒体处理。

## 编辑与恢复

工作台左上角提供文件、编辑、视图和帮助菜单。双击标题栏空白处可最大化或还原，右上角从左至右为最小化、最大化或还原、关闭和设置。点击齿轮打开独立设置页，点击返回或按 Esc 回到原窗口。

节点编辑器顶部菜单集中新建、打开、保存、FPPX、图编辑和布局。属性与节点库 dock 默认收起，可以停靠、浮动和关闭；在视图菜单展开。节点库单击预览，双击或拖到画布创建。画布快捷键支持复制、粘贴、撤销、重做、全选与删除；文本输入优先处理自己的快捷键。

独立图文档保存为 JSON。FPPX 用于交换方案，支持通过后端进行 AES-128/256 加解密。自动草稿与正式文档分开存放，重新打开同一对象时可选择恢复。使用「另存为」可保留原文件的草稿。容器按所选文件的顺序识别草稿。

「配置库」可管理命名模板、打开最近的图文档和导入 FPPX。模板会去除素材路径。「设置」提供搜索、界面和画布外观、运行环境、队列、AI、MCP 及扩展等选项。AI 和 MCP 均为可选功能，日常编辑与本地处理可独立使用。

| 目录 | 内容 |
| --- | --- |
| [qt_app](qt_app/) | Qt 桌面应用及模块、自动回归 |
| [server_cpp](server_cpp/CMakeLists.txt) | 原样 C ABI 后端、FPPX、媒体与插件运行时 |
| [plugin_sdk](plugin_sdk/README.md) | 插件 Schema、示例和构建工具 |
| [docs](docs/index.md) | 现有中文产品手册与规则参考 |

项目采用 [MITNC-1.0](LICENSE) 自定义源代码可用许可证（非 OSI 批准的开源许可证），排除 Anthropic 及其关联实体/系统。Qt、运行库、FFmpeg 和其他依赖分别遵循各自许可证。发布与分发前应按实际安装产物保留相应许可证与告知。
