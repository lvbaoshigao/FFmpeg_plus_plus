# 开发指南与系统架构

本章面向维护宿主应用和原生后端的开发者。编译命令见[构建指南](../build/index.md)，扩展节点应先阅读[插件开发](../plugins/development.md)。本文描述当前开发工作区；与标签版的差异见[版本与迁移](../reference/versions.md)。

开发无 WASM 的语言、图标与技能扩展，见[数据包开发指南](./plugin-data-packs.md)。

## 模块职责

| 模块 | 负责内容 | 主要入口 |
| --- | --- | --- |
| Flutter 页面与控件 | 媒体导入、节点与参数编辑、队列展示、设置 | [页面](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/ffmpegpp_gui/lib/pages)、[步骤表单](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/ffmpegpp_gui/lib/widgets/step_editors) |
| 模型与图编译 | 节点/连线序列化、类型与结构校验、执行计划和输出路径 | [models.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart)、[GraphExecutor](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart) |
| 应用状态与调度 | 文件/容器、配置应用、任务并发、取消、历史与临时文件 | [AppState](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart) |
| Dart 后端客户端 | 请求关联、超时、轮询、进度和错误分发 | [BackendClient](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/backend_client.dart)、[NativeProcessManager](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/native_process.dart) |
| C++17 原生库 | 请求分发、媒体探测、FFmpeg 进程管理、FPPX 编解码及 WASM 运行时 | [原生入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/dll_main.cpp)、[处理器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/handlers.cpp) |
| FFmpeg / ffprobe | 实际媒体编码、滤镜与媒体信息探测 | 由应用设置和后端路径配置确定的程序 |
| 插件 SDK 与宿主管理器 | 声明式表单、WASM ABI、权限与动态节点目录 | [插件内部架构](../plugins/architecture.md)、[插件 API](../plugins/api.md) |

应用主要通过共享库 FFI 通信。目录名 `server_cpp` 和类名 `NativeProcessManager` 不表示 GUI 必须另开一个 HTTP 后端服务。CMake 另有可选独立可执行目标，GUI 的主要部署仍是共享库。

## 从编辑到执行的数据流

`媒体探测 → PipelineGraph → 图校验/执行计划 → BackendCall 列表 → 任务调度 → FFmpeg/本地步骤 → 结果与历史`

1. 导入阶段探测真实媒体，获得时长、尺寸和轨道；此阶段不生成成品。
2. 编辑器维护图和草稿，正式保存提交到文件、容器或配置库。快捷配置也转换为图执行。
3. 图编译根据数据线、控制线和逻辑块构造计划。节点在画布上的位置不决定顺序；部分兼容操作可能合并为一次后端调用。
4. AppState 将计划加入队列并执行。部分步骤在 Dart 侧执行，其他步骤交给 C++，不能假设每个节点都对应一个独立原生 action。
5. 原生库启动媒体进程并返回进度和最终响应。任务记录同时受取消、输出有效性和插件实时状态检查约束；计划输出路径不是已产生文件的证明。

图校验、配置文件导入和真实媒体执行是不同层次。原生格式校验不替代图对当前插件目录的校验，图结构正确也不保证设备具有所需编码器。

## 并发与进程边界

GUI 的“同时启用任务数”控制应用调度，媒体解析线程数控制探测；C++ 普通媒体工作队列和辅助请求线程还有自己的限制。它们不能作为相互等价的并发数。

WASM 在原生后端进程内的受限运行时中执行，媒体处理则由宿主绑定路径并启动 FFmpeg。WASM 内存/fuel 配额不能替代外部 FFmpeg 的资源约束。暂停依赖当前确有可冻结的进程；历史恢复不支持编码断点续传。

桌面分离面板由[多窗口服务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/multi_window.dart)管理。Windows/macOS 使用独立 Flutter 引擎，Linux 使用独立进程；关闭面板时须同时处理尚未完成的创建、通信订阅与窗口生命周期。Linux 音频试听还依赖系统 libmpv，见[Linux 构建](../build/linux.md)。

## 配置与持久化边界

| 数据 | 管理方式 | 维护要求 |
| --- | --- | --- |
| 应用设置、配置库与任务历史 | [ConfigService](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/config_service.dart) | 经过服务读写，保留旧数据兼容及中断写入处理 |
| AI Key 等凭据 | 现有安全存储 | 不放入示例、日志、主题或 AI 目录包 |
| 编辑草稿 | 编辑器草稿服务 | 与正式保存区分，不作为完整工程备份 |
| FPPX 交换文件 | [FppxService](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/fppx2_service.dart) → C++ 编解码 | 按文件头识别格式，不用应用版本推算文件版本 |
| 插件状态与设置 | 插件管理器和存储 | live 声明负责授权，图快照只保留显示信息 |

## 修改内置节点的检查点

新增类型前，确认是否可通过插件或已有通用节点表达。确需修改宿主时，联动检查模型枚举及旧序号、节点选择器、类型推导、属性表单、图编译、本地/原生执行、FPPX 类型注册与参数校验、AI/MCP 目录及配置兼容。仅添加枚举、表单或文档名称不会获得可执行功能。

修改既有参数时，应明确旧文件省略字段的默认行为和已有字段的含义，不在原有键下静默改变语义。涉及插件包、图格式和请求协议时，应分别维护版本约束与能力检查，不能只提升界面显示的版本号。

## 开发与验证入口

在完整 checkout 中按[构建前准备](../build/index.md)安装工具链。Flutter 检查在 GUI 目录执行：

```sh
cd ffmpegpp_gui
flutter pub get
flutter analyze
```

原生共享库构建在仓库根目录执行；Windows 工具链初始化见 [Windows 构建](../build/windows.md)：

```sh
cmake -S server_cpp -B server_cpp/build -DCMAKE_BUILD_TYPE=Release
cmake --build server_cpp/build --target ffmpegpp --config Release --parallel
```

构建后在目标平台实际验证后端连接、短媒体处理和插件启用；涉及 FPPX 时还应检查导入、导出及再次导入。记录工具链、产物版本与未验证范围，构建通过不能代替实机验收。插件 SDK 另有[构建与验证流程](../plugins/sdk.md)。文档维护与站点检查见[本地预览](../deployment/local.md)。
