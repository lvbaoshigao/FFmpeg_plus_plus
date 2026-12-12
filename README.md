# FFmpeg++ · Qt 桌面节点编辑器

本分支使用 Qt 6 Widgets 和 C++20 实现桌面节点编辑器，通过现有 C ABI 调用与 main 同步的 C++17 后端。画布、节点库、属性面板、图命令、逻辑门与逻辑块、JSON 文档、FPPX 和自动草稿组成同一编辑流程。共享 server_cpp、plugin_sdk 和协议文档保持一致，不等于 Qt 已迁移 main 中的 Dart 任务调度与服务。

简体中文 | [English](README_EN.md)

本分支已在 Qt Debug 插件 OFF/ON 和独立 shell 构建测试全绿后移除整个 Flutter 应用目录；Flutter 与移动端历史保留在 main。历史手册中的 Flutter 页面、快速模式、队列、设置、市场、AI/MCP 和执行监控不代表本分支已有相应 Qt 页面。当前范围与延期边界见 [功能矩阵](qt_app/docs/parity-matrix.md)；UI 后端的请求与生命周期规则见 [客户端接口](qt_app/backend/API.md)。静态逻辑探测和输出路径预览不执行媒体任务。

## 构建与运行

准备 CMake 3.21+、Ninja、支持 C++20 的编译器、Qt 6.8+（Core、Gui、Widgets、Test、Concurrent）及系统 OpenGL/XKB 开发依赖。默认回归测试还需要 Python 3、Node.js、支持 wasm32 的 Clang 和 wasm-ld（Linux 安装 clang 与 lld，macOS 使用 Homebrew LLVM）。后端自带所需格式依赖，媒体探测与真实媒体回归仍需要 PATH 中可用的 FFmpeg/ffprobe。插件解释器通过既有后端构建选项开启；默认关闭。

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

## 编辑流程

顶部菜单集中新建、打开、保存、FPPX、图编辑和布局。属性与节点库 dock 默认收起，可以停靠、浮动和关闭；在视图菜单展开。节点库单击预览，双击或拖到画布创建。画布快捷键支持复制、粘贴、撤销、重做、全选与删除；文本输入优先处理自己的快捷键。

正式保存使用 JSON 图文档，FPPX 用于交换和可选 AES-128/256 加密；加解密由既有后端完成。自动草稿与正式保存分开，保存失败保留编辑；重新打开同一对象可以恢复合法草稿。右键菜单提供定位粘贴、连接删除、逻辑块和设计探测。媒体容器从文件菜单建立，组合节点的专门任务路径不代表普通前后节点均参与执行。

| 目录 | 内容 |
| --- | --- |
| [qt_app](qt_app/) | Qt 桌面应用及模块、自动回归 |
| [server_cpp](server_cpp/CMakeLists.txt) | 原样 C ABI 后端、FPPX、媒体与插件运行时 |
| [plugin_sdk](plugin_sdk/README.md) | 插件 Schema、示例和构建工具 |
| [docs](docs/index.md) | 现有中文产品手册与规则参考 |

项目使用 [MIT License](LICENSE)。Qt、运行库、FFmpeg 和其他依赖分别遵循各自许可证。发布与分发前应按实际安装产物保留相应许可证与告知。
