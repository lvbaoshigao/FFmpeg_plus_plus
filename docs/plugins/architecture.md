# 插件宿主内部架构

> 本页保留 Flutter `main` 宿主与共享 SDK 的历史参考。Qt `qt-ui-port` 的安装入口、声明式宿主节点与执行边界以 [Qt 插件系统](./index.md) 和 [Qt 能力与开发](./qt-capabilities.md) 为准。Qt 通用 WASM 队列执行、宿主 I/O 与媒体分析续调尚未接通，不能按下文 Flutter 执行步骤推断可用。

本页面向维护宿主的开发者，描述当前 **6.0.0-beta3+2** 工作区如何安装、执行和应用插件贡献。插件作者先看[开发教程](./development.md)与[API](./api.md)，普通用户看[安装与使用](./usage.md)。插件系统属于 6.0.0 beta 开发阶段新增，不是历史 beta1/beta2 的功能。

## 从包到可用贡献

1. 插件页本地导入或市场下载得到有界字节，存储层先校验 ZIP 目录、路径、条目、压缩/展开与单文件预算。
2. 清单模型严格解析节点、字段、设置、语言与必需能力，管理器解析五种数据贡献并验证封面、图标、壁纸和可选模块；安装后保持禁用。
3. 启用检查应用范围、依赖、权限与预览确认。带 module 时调用 Basic_info/Node_info 与完整清单比较；无 module 的数据包不需要 Wasm 后端在线。
4. 管理器将已启用且验证的真实声明发布到节点、语言、图标目录；用户再选择或确认主题、AI 和技能导入。
5. 实验开关、版本变更及节点开关通过代次失效在运行时复核，图快照只辅助显示与保留数据。

## 模块分工

| 实现 | 主要职责 |
| --- | --- |
| [plugin_manifest](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manifest.dart) | 严格清单/节点/字段/设置/译文、语义版本、能力声明 |
| [plugin_storage](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_storage.dart) | ZIP、资源、版本记录、开关、设置及私有 data |
| [plugin_manager](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart) | 生命周期、依赖、generation/epoch、元数据比较、快照和续调 |
| [plugin_node_catalog](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_node_catalog.dart) | 向模型/编辑器发布真实可用节点及显示声明 |
| [plugin_runtime](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_runtime.dart) | Wasm 调用抽象、可信执行 timing、locale 与能力注入、诊断 |
| [plugin_permissions](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_permissions.dart) | 私有文件、HTTPS GET、授权与整轮累计预算 |
| [plugin_execution](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_execution.dart) | 本次媒体能力归一化、FFmpeg 结果字节限制和 none 结果 |
| [plugin_file_context](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_file_context.dart) | 设计/执行元信息，区分原始 source 与本次 input，无路径 |
| [plugin_contributions](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_contributions.dart) | 主题预设、旧 token 归一、AI 白名单与不覆盖用户的导入计划 |
| [plugin_wallpaper](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_wallpaper.dart) | 壁纸引用与实际图像检查，复用宿主壁纸优化 |
| [plugin_language_pack](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_language_pack.dart) | AppStrings 语言 envelope、目录、回退与活动 locale 快照 |
| [plugin_icon_pack](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_icon_pack.dart) | 图标 envelope、资源预算、实际解码及内置回退 |
| [plugin_skill_pack](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_skill_pack.dart) | 技能 JSON/Markdown/ZIP、提示词副本与稳定合并 |
| [plugin_marketplace](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_marketplace.dart) | 软件源、缓存、固定提交、发布附件/校验与包检查 |
| [plugin_market_preferences](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_market_preferences.dart) | 来源设置与系统安全存储中的仓库令牌 |
| [plugin_sdk](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_sdk.dart) | 按资产索引逐字节导出 SDK ZIP |

这些源码定位链接不代表未提交扩展已进入远端 main。当前版本与证据边界见[版本说明](../reference/versions.md)。

## Wasm、分析与媒体任务的两段执行

编辑器以清单字段渲染原生表单，可尝试可选 Node_editor_add，但回传仍需与清单一致。执行由 AppState 从 live 节点定义校验参数、输入/输出类型与节点状态，再构造 file_context、settings、语言和本次操作能力。

PluginManager.invoke 把 guest JSON 送到原生 plugin_invoke，后端辅助工作线程运行受限 Wasm，每次新建实例。guest 返回 host_request 时，管理器先检查 method、授权、路径/精确 origin、累计预算，再用原请求快照加 continuation/host_response 续调；只有 Node_execute 可以这样调用 I/O。

guest 返回完成结果后，AppState 再判断错误、none 或五种 operation。受限 FFmpeg 计划由普通任务 worker 执行，使用既有任务 ID、进度、暂停与取消；Wasm 辅助线程不直接执行外部 FFmpeg 媒体进程。原生 action 边界见[API 分层](./api.md#接口地图与调用边界)。

分析续调插入在guest计划与最终媒体执行之间。普通I/O仍按授权处理；media.analyze使用独立的可信回调，绑定当前输入和父taskId，走plugin_analyze普通worker。它不是新增Wasm import，也不是让guest选择任意后端action。

~~~mermaid
sequenceDiagram
    participant App as AppState
    participant M as PluginManager
    participant W as 新Wasm实例
    participant N as 原生普通worker
    App->>M: live节点、输入身份、回调与能力
    M->>W: 首轮固定请求快照
    W-->>M: media.analyze + stage
    M->>M: 校验ID、次数、大小、活动状态
    M->>N: plugin_analyze（可信绑定当前输入）
    N-->>M: 有界测量摘要或安全错误
    M->>M: 复核deadline、身份、结构、暂停与代次
    M->>W: 新实例：原请求 + continuation + host_response
    W-->>App: 根据本轮测量生成operation
    App->>N: 校验后执行最终媒体任务
    N-->>App: staging结果
    App->>App: 复核并原子发布
~~~

能力由当前FFmpeg/FFprobe的受限功能探测产生；缺失、坏对象或工具变更保守撤回，不用语法允许列表推断真实分析支持。元数据/编辑器没有当前执行绑定，离线安装能识别清单并保持禁用，启用/执行前必须检查实际后端。分析只返回loudness/silence/crop闭合摘要，没有路径、工具日志、媒体字节或无界区间/帧数组。

管理器整轮只持有一个预算对象。guest、普通I/O和一般续调计原time_ms，分析区段计单次120秒/累计240秒并受3次分析、共享16个ID及字节账本限制；暂停仍消耗deadline。音频响度/静音需要完整轨道，裁切只取有限不同PTS样本。分析完成后必须复核本轮输入与状态，再进入新Wasm；不能保留前次测量缓存代替本轮事实，也不能在guest忙等。

最终计划仍由既有输出语法和媒体限制独立校验。分析成功不保证编码成功；无测量结果也不等于optional output.none。AppState持有staging所有权，取消或代次失效的晚到成功只能清理，不能发布旧结果。这样两段执行的授权与产物边界仍在宿主，guest负责可复测的“测量到计划”业务。精确预算/失效规则见[安全reference](./security.md#媒体分析绑定与累计预算)。

原生入口：[Wasm 执行器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_runtime.cpp)、[action 路由](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/dll_main.cpp)、[FFmpeg 计划校验](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_ffmpeg.cpp)、[后端客户端](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/backend_client.dart)、[应用执行整合](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart)。

## 图身份、代次与持久化

图持久化 type=plugin，params._plugin 保存插件/节点身份、版本、schema_version 及显示 snapshot，params.values 保存用户值。plugin:ID/node 的 catalog 描述符只用于创建，不是持久化节点类型。缺包或禁用时仍可展示快照和参数；真正执行必须重新取得当前已启用声明。

连接策略共用于画布、AI/MCP、独立窗口、快捷配置和执行前校验；两端 deny 都可以拒绝，不能放宽基本媒体/图限制。显示颜色以用户覆盖优先。可选产物独立记录 pending/真实文件/none，不能用预定路径或旧文件假装本次产物；独立支路和本次循环已生成文件按真实状态保留。

执行前、应用计划前和媒体完成后都复查插件版本、代次和节点开关。禁用、升级、卸载或任务取消会撤销旧调用的有效性；恢复任务也不会直接信任持久化的底层 FFmpeg action。

关联实现：[公共连接策略](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_connection_policy.dart)、[节点编辑器插件表单](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/plugin_step_editor.dart)。

## 数据贡献与资源所有权

语言/图标目录由已启用验证插件重建，禁用后回退；图标实际解码完成才发布。主题预览先归一白名单值，壁纸在内存验证并优化，用户确认才写宿主背景副本。

AI 目录与技能导入先预览、再生成独立副本，新项禁用；合并保留既有模型/技能和凭据。来源插件卸载不删除用户确认后拥有的主题、壁纸、AI/技能副本。技能指令只附加到 AI 提示词，不提取或执行伴随脚本。

插件设置独立存储，调用期捕获快照，升级/回滚以 live schema 对旧值重新筛选。语言和能力也是首轮快照；文件上下文每次执行、重试、循环重新探测。Wasm、I/O、包资源、图导入和 FFmpeg 各自计预算，不承诺全平台绝对 RSS。

## SDK 资产链路

仓库 plugin_sdk 是编辑源；同步工具把列表中的文件逐字节镜像为 Flutter 扁平资产，并生成恢复原目录路径的索引，公开 Schema 同步由相同源产生。应用 PluginSdk.createArchive 读取索引导出 ZIP，不编译示例、不更新历史下载。

维护者应先更新源与同步清单，再同步并运行 --check，最后从应用实际导出目录重新构建。命令、工具参数及本轮验证见[SDK 文档](./sdk.md)。
