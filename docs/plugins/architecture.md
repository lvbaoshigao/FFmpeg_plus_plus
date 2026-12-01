# 插件内部架构

本页说明[当前开发工作区](../reference/versions.md)中的实现分工与数据流，供维护宿主时定位代码。外部包字段、请求、响应与 WASM ABI 以 [API 参考](./api.md)为准；SDK 开发者从[开发流程](./development.md)进入。插件系统及后续扩展不属于已发布 beta2 的功能承诺。

## 安装、启用与调用

1. 插件页把包交给存储层，先校验 ZIP 目录、路径、条目和解压预算，再读取清单。
2. 清单模型校验字段与语义，管理器检查贡献、设置、必需能力及包内模块/资源。安装后保持禁用。
3. 启用时验证版本范围、依赖、风险确认与权限，调用模块元数据并与规范化清单比较；可用节点发布到目录。
4. 编辑器从目录读取真实声明并构建宿主表单。每个节点的启用状态与插件级设置由管理器保存，停用不会破坏现有图。
5. 执行时从实时声明校验参数、输入媒体和节点状态，捕获设置、语言与能力快照，并重新构造当前文件上下文。
6. 后端辅助工作线程运行有界 WASM 调用。需要宿主 I/O 的续调在管理器内经过权限和整轮预算检查，再以新实例继续。
7. 完成响应由执行层校验；媒体计划交回正常任务队列，使用既有进度、暂停与取消路径。

WASM 辅助工作线程只运行 guest 调用。外部 FFmpeg 媒体进程由普通任务系统持有，不在该线程中直接执行；两者资源预算分开。

## 模块分工

| 位置 | 主要职责 |
| --- | --- |
| [plugin_manifest.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manifest.dart) | 清单、节点、字段、设置、翻译、版本与能力的严格模型；元数据规范化与参数验证 |
| [plugin_storage.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_storage.dart) | 有界 ZIP 校验、包资源、版本记录、节点开关与独立设置持久化 |
| [plugin_manager.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart) | 生命周期、依赖、generation/epoch、启用校验、调用快照及宿主续调 |
| [plugin_node_catalog.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_node_catalog.dart) | 为模型和编辑器发布可用节点与显示声明；不以图快照授予执行能力 |
| [plugin_runtime.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_runtime.dart) | `PluginRuntime.invoke`、宿主 locale 规范化、能力列表和回调适配 |
| [plugin_execution.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_execution.dart) | 后端能力归一化、操作/无产物结果验证、FFmpeg 参数字节预算 |
| [plugin_file_context.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_file_context.dart) | 区分原文件与当前输入；执行前 stat/probe，仅传无路径元信息 |
| [plugin_contributions.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_contributions.dart) | 白名单主题、AI 目录、预览差异与不覆盖用户配置的合并计划 |
| [plugin_wallpaper.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_wallpaper.dart) | 包内壁纸引用与实际图像校验，复用宿主壁纸导入服务 |
| [plugin_sdk.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_sdk.dart) | `PluginSdk.createArchive()` 从资产索引生成 SDK ZIP，由调用者选择保存位置 |
| [app_state.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart) | 实验开关联动、实时执行状态、任务与产物发布 |
| [graph_connection_policy.dart](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_connection_policy.dart) | 画布、AI/MCP、独立窗口、快捷配置及执行前共用的连接约束 |

源码链接用于定位类和函数；当前工作区的新增实现可能尚未进入远端 main，版本范围见[版本与文档适用范围](../reference/versions.md)。

## 后端桥接

宿主通过现有 `NativeProcessManager.requestWithTimeout` 请求后端插件能力及模块调用，后端沿用 `BackendClient` 的标准成功/数据封装。原生 WASM 沙箱限制导入、导出、线性内存与执行预算，Flutter UI 线程不执行 guest。文件与网络 I/O 由宿主管理器接管，不新增任意 guest 原生接口。

`plugin_ffmpeg` 与普通媒体任务共用 worker、任务 ID、进度、暂停和取消。后端根据当前公布的安全语法校验计划并绑定唯一本地输入/输出；安全允许列表不能证明实际 FFmpeg 构建含相应编码器或滤镜。实现入口见 [plugin_ffmpeg.cpp](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_ffmpeg.cpp)。

## 图持久化与执行身份

图中只保存插件身份、版本、参数与显示快照，载体沿用追加的 `PipelineStepType.plugin` 和对应原生节点类型，不改变既有类型索引。精确封装见 [API 的持久化说明](./api.md#节点声明及宿主-ui-扩展)。缺失或禁用插件时，快照允许保留显示与数据；恢复执行仍需真实安装、启用且兼容的声明。

编译器把插件步骤交给宿主执行层，执行层重新产生操作计划。恢复任务时不能直接信任持久化的底层 FFmpeg action。调用前、应用计划前与媒体处理后均复查插件版本、generation 和节点启用状态，防止运行期间升级、禁用或卸载留下过期授权。目标媒体改变时，临时文件与最终产物使用相应格式规则。

## 扩展接入点与资源所有权

插件设置独立存储，升级和回滚只保留符合实时字段声明的值并补默认值；一次逻辑调用及续调共用同一份设置和语言快照。管理器覆盖调用方伪造的能力列表，文件上下文每次执行、重试与循环重新探测；图快照和设计阶段信息不能代替实际输入。

连接策略会在编辑和执行前检查两端实时拒绝规则，原生格式验证只验证快照形状与图的基本约束。显示颜色按用户覆盖、已启用声明、缺失插件显示快照、宿主主题依次选择。

可选产物经过显式结果模型进入任务系统，待定、生成产物和无产物分别持久化。无产物只停止依赖它的数据支路，独立分支继续；循环中已经发布的本次真实产物保留，旧目的路径不构成本次产物。字段和结果约束统一见 [API](./api.md#请求上下文与结果)。

壁纸在预览前完成解码和优化，预览不写入配置；确认后由宿主拥有背景副本，插件生命周期不删除已应用副本。WASM、FFmpeg、插件包与图导入预算分别执行，不能据此声称全平台的绝对 RSS 上限；插件预算见[安全说明](./security.md)，图文件导入边界见[节点文件格式](../node-files/index.md)。

## SDK 资产链路

仓库 `plugin_sdk/` 是可导出 SDK 的编辑源。同步工具将审核后的文本逐字节镜像到 Flutter 扁平资产，并生成保留原归档路径的索引；公开 Schema 同步使用同一源。`PluginSdk.createArchive()` 从索引加载资源，保留原目录结构生成 ZIP，错误向界面抛出。导出不编译示例，也不会自动更新站点已有的 WASM/插件下载包；检查方式见 [SDK 文档](./sdk.md#资产镜像与导出)。
