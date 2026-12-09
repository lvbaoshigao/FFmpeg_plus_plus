# SDK 工具、测试与发布

应用导出的源码 SDK 与仓库 plugin_sdk 同源，供当前 **6.0.0-beta3+2** 工作区插件开发。站点已有 .fppplugin/Wasm 下载是独立维护的历史产物，不会因同步源码自动更新。本页说明工具参数与验证边界；编写流程见[开发教程](./development.md)，ABI 见[API](./api.md)。

## 工作目录和工具依赖

以下构建命令均在**解压后的 SDK 根目录**执行；仓库开发者可进入 plugin_sdk 后使用。依赖 Python 3.9+；Wasm 编译需 clang+wasm-ld，运行显式/自动自测还需 Node.js。纯数据包无需编译器或 Node。

builder 按独立进程参数调用工具，不拼 shell、不自动下载依赖。C 用 C11，C++ 用 C++17 freestanding 模式，关闭标准库、exceptions、RTTI、SIMD、atomics 等非本 ABI 目标；链接使用 --no-entry、--export-memory、有界线性内存。不是普通 WASI 程序或 native DLL/SO。

## 编译示例

~~~sh
python3 tools/build_plugin.py --self-test
python3 tools/build_plugin.py --example examples/video-flip --output dist/video-flip.fppplugin --self-test
python3 tools/build_plugin.py --example examples/media-toolkit --output dist/media-toolkit.fppplugin --emit-wasm dist/media-toolkit.wasm --self-test --fixtures dist/media-toolkit-selftest.json
python3 tools/build_plugin.py --example examples/theme-ai --output dist/theme-ai.fppplugin --self-test
~~~

默认命令输出 dist/audio-gain.fppplugin。数据示例的更多命令见[贡献教程](./contributions.md)。命令失败不应继续安装旧产物，先检查非零退出码与错误。

### builder 参数

| 参数 | 作用、路径基准 |
| --- | --- |
| --example DIR | 选择示例/插件目录，默认 SDK 的 examples/audio-gain；显式相对路径按当前终端目录解析 |
| --output FILE | 必须以 .fppplugin 结尾；默认 SDK 的 dist/audio-gain.fppplugin；显式相对路径按当前终端目录解析 |
| --clang FILE | 指定 clang，不能传 emcc 包装器；省略时查工具链环境和 PATH |
| --wasm-ld FILE | 指定 Wasm 链接器，支持仅带版本名的安装 |
| --source FILE | 可重复；源路径相对选定 example，支持 .c/.cc/.cpp/.cxx；显式列表覆盖 build.json |
| --emit-wasm FILE | 额外保留编译模块，路径按当前终端目录；纯数据包拒绝 |
| --self-test | Wasm 运行 Node 自测；纯数据包执行声明与资源检查 |
| --test-cases FILE | 选择外部 JSON 套件，路径按当前终端目录；纯数据包拒绝 |
| --fixtures FILE | 保存测试过的请求/响应与插件身份，触发 Wasm 自测；纯数据包拒绝 |

编译器自动发现包含 WASI_SDK_PATH/bin/clang、EMSDK/upstream/bin/clang 和可用 LLVM 名称；显式参数优先。源文件未显式指定时使用 build.json 的 sources，缺配置则回退 plugin.c。构建的临时目录自动清理；需要原始产物时使用 emit/fixtures，不依赖临时路径。

## 示例与 fixture

| 示例 | 学习重点 |
| --- | --- |
| audio-gain | 最小音频操作、单节点字段、有界参数拒绝 |
| video-flip | 视频翻转与 select 字段 |
| media-toolkit | C/C++ 多源三节点、受限 FFmpeg 计划、音频转图像与扩展声明 |
| theme-ai | 无 Wasm 主题/AI 目录，背景透明度和移动主题 |
| language-ja、language-zh-hant | 部分界面翻译与缺译回退 |
| icon-pack | 静态图标；先运行 make_icons.py 生成小 PNG |
| agent-skills | 导入为默认禁用宿主副本的 AI 技能 |

Media Toolkit 声明设置、默认颜色、分类、连接规则与可选输出，但其业务目前仍返回 FFmpeg 计划。不要把声明存在当作 guest 已读取设置或已返回 none；这些行为还要单独写用例。

### 自测 JSON

示例有 selftest.json 时，builder **自动运行**它，即使未写 --self-test 也需要 Node。--test-cases 选择外部文件；上限 1 MiB、1–1024 个用例。根可以是 cases 数组或含 cases 数组的对象。

单步包含 name、entry、request 和 response（也接受 expected_response）。多步用例使用 steps 数组，1–128 步，每步同样写完整请求和预期响应，可继承用例 entry。每一步都会创建新 Wasm 实例，续调请求必须显式含 continuation 和 host_response，测试器不会替你执行宿主 I/O。

工具始终独立比较 Basic_info/Node_info 与清单，不能用自定义预期绕过元数据。FPP_EDITOR_JSON 由首节点 fields 生成，多节点不应直接对所有 node_id 返回同一宏；可省略可选 Node_editor_add 或正确分派。

站点[协议 fixture](/examples/plugin-fixtures/protocol-fixture.json)是 JSON 契约集合，不含可执行模块，不能直接导入为插件。--fixtures 则保存本次真实测试的请求/响应，供原生验证对照，也不是替代真实模块的插件包。

## 包资源和导出布局

builder 自动收集清单、可选模块、Basic_info.Icon、每个主题 wallpaper.path 和图标包 icons 引用。不运行包内脚本，也不递归带上无关源码。精确资源路径可被共享，只在 ZIP 存一份；预算按各协议计算。缺失、符号链接、非法路径、大小写冲突、格式/尺寸或大小超限都会拒绝。

构建器可检查结构、图像容器和预算；宿主仍执行更完整的语义、图像解码、权限与状态检查。用 ZIP 查看器检查根清单和引用资源后，再导入目标应用实际运行。

### 历史下载产物

| 下载 | 当前使用边界 |
| --- | --- |
| [Audio Gain](/examples/plugin-demo.fppplugin)、[Video Flip](/examples/video-flip.fppplugin) | 基础操作与导入流程；需要验证当前源码时重新构建，不宣称本轮重编译了这些下载 |
| [Media Toolkit](/examples/media-toolkit.fppplugin) | 基础三节点；历史清单缺少当前设置、必需能力及新增节点元数据 |
| [主题/AI](/examples/plugin-theme-ai.fppplugin) | 基础玻璃主题及目录；历史包不含当前新增透明度、移动主题或壁纸 |

历史包和 SDK 源不自动同步，不能只更新 JSON 预期而保留旧模块。把新构建输出写本地 dist 或临时目录，避免覆盖站点下载后造成来源混淆。

## 本轮验证与实际边界

本轮文档核对在 Linux 上使用 Python 3.13.5、Node.js 24.22.3、clang/LLD 19.1.7，使用当前未提交工作区 SDK；所有产物写临时目录，未改应用资产或站点下载。

| 验证 | 实际结果 |
| --- | --- |
| python3 -m unittest discover -s tests -v | 17 项中 13 项通过，4 项因未安装可选 jsonschema 而跳过 |
| Audio Gain 编译与 Node 自测 | 16 用例通过，包、Wasm、fixture 生成 |
| Video Flip 编译与 Node 自测 | 12 用例通过，包、Wasm、fixture 生成 |
| Media Toolkit 多源编译与自测 | 57 用例通过，包、Wasm、fixture 生成 |
| theme-ai、两种语言、icon-pack、agent-skills 构建 | 5 个纯数据示例均成功打包 |

这些结果证明文档使用的现有 SDK 命令和 guest 示例在该环境可用，未验证所有平台或目标应用中的实际媒体处理。数据包回归不含完整 Flutter 图片解码；Node 自测不代表原生 Wasm 的全部沙箱、图校验、任务取消与 FFmpeg 编码都已通过。

## 资产镜像与导出

本节只供仓库维护者，下载的 SDK 不含同步工具。编辑源是仓库 plugin_sdk；更新头文件、Schema、examples/tools 或参考数据时，先维护同步脚本的源列表，再在**仓库根目录**运行：

~~~sh
python3 plugin_sdk/tools/sync_assets.py
python3 plugin_sdk/tools/sync_assets.py --check
~~~

同步同时生成 Flutter 扁平资产、原目录索引和公开 Schema；不要手工修改镜像。应用导出时由 PluginSdk.createArchive 按索引逐字节恢复 ZIP 目录，导出不编译例子，也不更新站点现有包。

下载的 SDK 应保留头文件、Schema、构建工具、示例源码/配置/自测、语言 key 参考及图标生成脚本。实际导出后从该目录重新运行构建，才能检查交付的 SDK，而不是仅检查仓库源。

## 发布前检查

1. 在目标宿主核实 app_version、api_version、required_capabilities 与依赖，记录当前构建；不要把示例 beta2 范围当历史发行支持证明。
2. 同步修改清单、业务与用例，编译并自测；节点插件在应用里实际处理可重复测试媒体，检查内容和格式。
3. 检查权限拒绝、预算、取消、禁用/卸载、升级及回滚。可选产物、设置读取、连接规则与上下文未知值按实际使用写验证。
4. 数据贡献检查预览取消、确认、资源解码、缺译回退与禁用行为；技能/API 导入副本默认关闭并保留已有数据。
5. 发布只分发 .fppplugin 与必要说明，保持身份/参数契约。按[市场附件规则](./marketplace.md#下载包从哪里来)命名，记录 SHA-256、工具链和未覆盖平台。

SDK 源沿用仓库 MIT 许可证。源码依据：[构建器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/build_plugin.py)、[Node 自测](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/self_test.mjs)、[SDK 资产同步](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/sync_assets.py)、[应用导出器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_sdk.dart)。
