# 插件宿主 API v1 参考

> 本页保留 Flutter `main` 宿主与共享 SDK 的历史参考。Qt `qt-ui-port` 的安装入口、声明式宿主节点与执行边界以 [Qt 插件系统](./index.md) 和 [Qt 能力与开发](./qt-capabilities.md) 为准。Qt 通用 WASM 队列执行、宿主 I/O 与媒体分析续调尚未接通，不能按下文 Flutter 执行步骤推断可用。

本页按当前工作区 **6.0.0-beta3+2** 的 Flutter 宿主、原生 Wasm 执行器及 SDK 实现整理。插件系统在 6.0.0 beta 开发阶段引入；此页不把开发中的 beta3 当作已发布版本。操作教程见[第一个节点](./getting-started.md)，数据包步骤见[贡献教程](./contributions.md)。

## 插件接口与软件其他接口的分层

本页是**插件作者入口**，不是 FFmpeg++ 软件所有 API 的总目录。跨层使用时按调用者和能力来源选接口：

| 接口范围 | 谁调用、做什么 | 授权与边界 | 完整文档 |
| --- | --- | --- | --- |
| 插件 Wasm ABI、续调、媒体 operation 与数据贡献 | `.fppplugin` guest 由宿主加载，贡献节点、主题、AI 目录、语言、图标或技能 | 2 个 ABI import / 4 个业务入口；文件与 HTTPS GET 走声明加用户授权；媒体路径仍由图和宿主管理 | 本页下文，[开发教程](./development.md)及[用户指南](./usage.md) |
| 应用原生后端 FFI / JSON action 协议 | 应用自身、使用共享库的桌面客户端或原生工具通过 C ABI 初始化后端、发送带 ID 的 JSON action 并轮询回应 | 这是宿主后端集成接口，有共享库生命周期、请求 ID 和拥有权规则；一般媒体 action 不等于插件可调用的 API | [原生后端 FFI 与 JSON 协议](../development/backend-api.md) |
| MCP HTTP JSON-RPC 工具与资源 | 外部 MCP 兼容客户端连接正在运行的 FFmpeg++ 服务，读取工具/资源并按 MCP 权限请求操作 | 与内置 AI 聊天权限、插件权限均分离；默认回环；局域网监听需令牌；实际能力按工具与权限配置 | [MCP 服务与外部客户端接入](../features/mcp.md) |
| 宿主内部 Dart/Flutter 服务 | FFmpeg++ 应用自己的 UI、图编辑器、后端客户端与插件管理器彼此调用 | 内部实现接口，不等于供第三方直接加载的稳定 SDK；插件不能 import 应用类、任意 FFI 或 Widget API | [内部架构](./architecture.md)与上表中的专用接口文档 |

应用提供的三个接口域**相互独立**：原生 JSON action 是进程内后端协议，MCP 是给外部 MCP 客户端的 HTTP 服务，插件 Wasm ABI 是受限扩展协议。不会因为某个名称或底层能力相似就相互授予权限；不要把原生 `transcode`、MCP 工具或内部 Dart method 写成 guest 能调用的操作。

## 接口地图与调用边界

| 层次 | 当前实现 | 谁调用谁 |
| --- | --- | --- |
| Wasm ABI | 2 个导入、4 个业务入口，另有线性 memory | 宿主调用 guest 入口；guest 通过两导入读写 JSON |
| 可选宿主 I/O | file.read、file.write、http.get 共 3 个 method | guest 返回 host_request，管理器处理并以新实例续调 |
| 媒体分析续调 | media.analyze；loudness、silence、crop 三个 analyzer | 宿主绑定当前输入并运行受限分析，guest 根据摘要生成最终计划 |
| 媒体操作桥 | media.copy、audio.volume、video.flip、video.scale、ffmpeg.execute 共 5 个 operation | guest 返回计划，应用校验后调度媒体任务 |
| 数据贡献 | 主题、AI 目录、语言、图标、Agent 技能共 5 类 envelope | 宿主解析清单；用户选择或确认应用，不调用 guest |
| 应用内部原生桥 | plugin_capabilities、plugin_set_root、plugin_invoke、plugin_ffmpeg、plugin_analyze 共 5 个 action | Flutter 与 C++ 后端之间使用，guest 无权直接调用 |

**当前没有名为 host_call 的 Wasm import 或任意 action 分发器。** 宿主 I/O 使用下文的 host_request/continuation JSON 协议；把 action 或 method 塞进最终媒体响应，不会获得其他应用能力。应用的 FFI 导出、MCP 工具、图编辑服务和 Flutter 类方法都不是插件 ABI。SDK 头文件中的 JSON 与计划函数是 guest 内联工具，也不会新增宿主权限。

除明确可选项外，清单及各 envelope 拒绝未知字段。JSON 示例中的省略片段只用于说明对应对象；完整可打包示例见 SDK。请求、响应、清单、资源和执行分别受[预算](./security.md#资源预算与异常隔离)限制。

## 包布局与清单

.fppplugin 是 ZIP，根目录必须有 manifest.json。带节点的包再包含清单 module 引用的 Wasm；封面、壁纸和图标资源放在各自引用的相对路径。

~~~text
my-plugin.fppplugin
├── manifest.json
├── plugin.wasm           # 仅带模块的包需要
└── assets/               # 仅按清单引用携带资源
~~~

以下清单可以作为数据包起点；它没有节点、模块或外部权限：

~~~json
{
  "format_version": 1,
  "id": "org.example.starter",
  "api_version": 1,
  "app_version": ">=6.0.0-beta3 <7.0.0",
  "Basic_info": {
    "Name": "Starter", "Version": "1.0.0", "IsPreview": true,
    "Summary": "A data-only package."
  },
  "permissions": {"files": {"read": false, "write": false}, "network": []}
}
~~~

### 根字段

| 字段 | 必需性、类型与作用 |
| --- | --- |
| format_version | 必需，整数 1，包格式版本 |
| id | 必需，最多 128 字符的小写反向域名标识，例如 org.example.audio-tools；应用以此识别升级 |
| api_version | 必需，整数 1，宿主 ABI 版本 |
| app_version | 必需，最多 1024 字符的版本约束；空格连接至多 16 个比较器，支持 =、>、>=、<、<=；无前缀为精确版本，单独 * 表示不限制 |
| Basic_info | 必需，基础信息对象，见下表 |
| module | 可选，最多 240 字符、以 .wasm 结尾的包内路径；声明节点时必需 |
| Node_info | 可选，至多 128 个节点声明，默认 []；节点 ID 不重复 |
| permissions | 可选，私有文件读写与精确 HTTPS origin，默认全部拒绝 |
| limits | 可选，memory_mb、time_ms、fuel；默认与上限见[权限与预算](#权限、预算与依赖声明) |
| dependencies | 可选，至多 32 个依赖，默认 []；不得自依赖或重复 |
| settings | 可选，插件级表单定义，与节点参数分开存储 |
| required_capabilities | 可选，至多 32 个去重能力名，默认 []；未知或不可用的必需能力会拒绝 |
| themes、ai_configs | 各自可选，至多 64 个对应贡献对象，默认 [] |
| language_packs、icon_packs、skill_packs | 各自可选，至多 64 个对应贡献对象，默认 []；同包不允许重复 locale、图标包 ID 或技能包 ID |
| languages | 可选，至多 32 个支持的 locale；规范化后不重复。它只声明语言，不提供应用译文 |

版本使用语义版本的预发布排序，构建元数据不改变优先级。应用范围只表达作者约束；仓库示例保留的 >=6.0.0-beta2 <7.0.0 不能证明历史 beta2 含插件。当前管理器用 6.0.0-beta3 做插件范围匹配，应用包版本为 6.0.0-beta3+2；需要扩展时同时声明能力。

包路径最终按存储层的可移植规则检查：仅 ASCII 字母、数字、下划线、点、连字符及斜杠，最长 240 字符。拒绝绝对路径、反斜线、盘符、URL、空段、.、..、末尾点、Windows 设备名、大小写折叠后重复路径、符号链接和特殊文件。

### Basic_info

| 字段 | 类型、限制与作用 |
| --- | --- |
| Name | 必需，非空白字符串，至多 120 字符 |
| Version | 必需，语义版本字符串，至多 256 字符；与包的其他版本号无关 |
| IsPreview | 必需，bool；true 时启用前增加稳定性确认 |
| Summary | 必需，字符串，可空，至多 4096 字符 |
| Author | 可选，至多 120 字符；空白归一为未提供，仅作显示 |
| Icon | 可选，包内 PNG/JPEG/WebP/GIF 路径；资源不超过 512 KiB，扩展名须与签名对应 |
| localizations | 可选，按 locale 提供 Name、Summary 译文；原始字段仍必需 |

基础信息和节点、字段的文本禁止 NUL。声明本身不会授予运行、网络或文件权限。

## 节点声明及宿主 UI 扩展

插件通过声明选择宿主现有表单，不注入 Widget、HTML、Dart 或原生视图。v1 媒体节点固定一入一出；IsLogic 控制是否接入既有使能/状态控制，并不把节点声明成布尔门。

~~~json
{
  "id": "audio_gain", "name": "Audio Gain", "fun": "Adjust audio gain.",
  "IsLogic": true, "IO": {"inputs": 1, "outputs": 1},
  "input_types": ["audio"], "output_type": "audio", "schema_version": 1,
  "fields": [{"key": "decibels", "label": "Gain (dB)", "type": "number",
              "default": -6, "min": -60, "max": 12}],
  "default_color": "#2F80ED", "category": "transform"
}
~~~

| 字段 | 类型、默认与约束 |
| --- | --- |
| id | 必需，最多 128 字符，匹配 ^[A-Za-z][A-Za-z0-9_.-]*$；长期稳定身份 |
| name、fun | 必需，显示名称至多 120 字符；功能说明至多 4096 字符，可空 |
| IsLogic | 必需，bool |
| IO | 必需且只含 inputs、outputs，二者均为整数 1 |
| input_types | 省略为 video/audio/image 三类；提供时为 1–3 项去重子集，不能为 null 或空 |
| output_type | 必需，video、audio、image 之一；只有 ffmpeg.execute 能跨输入/输出类型 |
| schema_version | 省略为 1，当前只接受整数 1 |
| fields | 省略为空，最多 64 项，同节点 field key 不重复 |
| localizations | 只允许 name、fun 的显示译文 |
| default_color | 可选，不透明 #RRGGBB；使用 default_color.v1 |
| output_policy | required（默认）或 optional；使用 optional_output.v1 才依赖显式无产物能力 |
| category | source、transform（默认）、analyze、output、control 之一；分类不改变端口或执行语义 |
| connection_rules | 可选，附加连接拒绝规则，使用 connection_rules.v1 |

显示颜色按用户 node_color、启用的真实声明、缺失插件快照、宿主主题依次回退。图文件保存 type=plugin，params._plugin 保存 id/node/version/schema_version/snapshot，params.values 保存节点值。添加目录中的 plugin:插件ID/节点ID 是创建描述符，不能当作图文件的持久化 type；快照也不能作为执行授权。

### 参数与设置字段

每个字段只接受 key、label、type、default、min、max、options、localizations。

| 字段/类型 | 规则 |
| --- | --- |
| key | 必需，和节点 id 使用同一标识符规则，至多 128 字符 |
| label | 必需，非空白显示名称，至多 256 字符 |
| default | 必需，须符合本字段类型、范围和选项 |
| number | 有限数值；可带有限 min/max，包含端点 |
| integer | 精确整数；可带整数 min/max；浮点输入须无小数且在可精确表示范围内 |
| boolean | 严格 bool，不把字符串或 0/1 当作 bool |
| string | 可空字符串，至多 16384 字符，不含 NUL |
| select | options 必须含 1–128 个不重复非空字符串，每项至多 1024 字符；值与默认值须在其中 |
| min、max | 仅 number/integer 可用；min 不得大于 max |
| options | 仅 select 可用 |
| localizations | 只允许 label 译文，不翻译 key 或选项值 |

未知参数会拒绝，缺省参数补经过验证的 default。插件仍应在 guest 内检查业务条件；宿主表单不会实现自定义执行代码。

### 新增节点协议字段

清单 settings 形如：

~~~json
{"schema_version":1,"fields":[
  {"key":"quality","label":"Quality","type":"select",
   "default":"balanced","options":["fast","balanced","quality"]}
]}
~~~

只接受 schema_version=1 和 fields，至多 64 项。有效设置 JSON 不超过 64 KiB，按 pluginId 独立存储；它不是共享 AppConfig、节点 params 或 guest 可写私有文件。宿主把有效值注入每次请求的**顶层 settings**，丢弃调用方同名值。一次逻辑调用及其续调共用首轮快照；下次调用才读取新值。禁用保留，升级/回滚保留仍符合新定义的值，否则用新默认值；重置恢复默认，卸载删除。声明此功能使用 settings.v1。

connection_rules 仅含 upstream/downstream；存在的方向只含 deny 数组，各至多 64 个去重 selector。任一端拒绝即拒绝，规则不能放宽宿主的方向、媒体、单输入、控制或无环限制。

~~~json
{"upstream":{"deny":[{"category":"control"}]},"downstream":{"deny":[]}}
~~~

selector 必须恰为以下一种：

- {"builtin_type":"mediaCompress"}：当前稳定内置类型名，以宿主清单模型/Schema 枚举为准，不使用翻译后的显示名。
- {"plugin_id":"org.example.base","node_id":"tone"}：指定插件节点；分别使用插件 ID、节点 ID 规则。
- {"category":"control"}：使用上述五种分类之一。

### 本地化显示

Basic_info、节点、field 的 localizations 形如 {"zh-Hant":{"name":"音訊增益"}}，每个对象最多 32 个 locale，只翻译其允许的显示字段。每项不能是空对象；译文沿用原字段长度与可空规则，原始必需文本仍保留。

locale 首段为 2–8 个字母，后续为 1–8 个字母数字子标记，总长不超过 63。下划线归一为连字符，语言小写、四字母 script 首字母大写、两字母 region 大写；例如 ZH_hAnt_tw → zh-Hant-TW。规范化后重复项拒绝。逐字段回退顺序为完整 locale → 父标签 → en → 原始文本。Wasm 元数据须返回**完整声明及译文表**，不能按当前语言裁剪。

## 宿主能力

required_capabilities 是去重字符串数组，每项至多 128 字符，形式为小写名称.v正整数。当前识别如下 11 项，media_analysis.v1 还要求当前后端和本次输入绑定有效。必需能力未知或不可用时拒绝；它们只表示功能支持，**不授予 I/O**。

| 能力 | 用途 |
| --- | --- |
| settings.v1 | 插件设置与设置快照 |
| default_color.v1 | 节点默认颜色 |
| file_context.v1 | 无路径文件元信息 |
| optional_output.v1 | 显式成功无产物 |
| connection_rules.v1 | 附加连接拒绝规则 |
| theme_wallpaper.v1 | 包内主题壁纸 |
| plugin_languages.v1 | 清单 languages 语言声明 |
| language_packs.v1 | 应用语言包 |
| icon_packs.v1 | 静态 TablerGlyph 图标替换 |
| agent_skills.v1 | 导入为宿主副本的技能指令 |
| media_analysis.v1 | 仅 Node_execute 的受限当前媒体分析；独立于五个 operation 和文件/网络权限 |

使用扩展时列出所需能力，例如语言包同时列出 plugin_languages.v1 与 language_packs.v1。SDK builder 会要求非空 languages/language_packs/icon_packs/skill_packs 各自声明对应能力；当前管理器核对的是作者列出的必需能力，不会替清单补写声明。不要依赖宽版本范围让旧宿主忽略未知字段。

执行时读取宿主注入的 host.capabilities。媒体能力另由 host.operations 与 host.ffmpeg 协商，不存在单独授予 ffmpeg.execute 的用户文件权限；操作必须出现在本次能力列表中。host.file_context/host.optional_output 的 api_version 提示不能替代 capabilities。

## WASM ABI

目标是 freestanding WASM32。当前原生解释器为 WAMR 2.4.6，同进程陷阱隔离；不提供 WASI、guest 线程、SIMD、Core start、自动初始化、libc、浏览器 API 或原生动态库加载。必须有有界线性内存；SDK builder 导出 memory，初始 128 KiB、最大 16 MiB。提高清单 memory_mb 不会自动提高模块编译时的内存上限。

### 两个导入

模块名固定 ffmpegpp，签名均为 (i32, i32) → i32。C 名来自 SDK，不同于 import 名：

| import / C 声明 | 参数与成功结果 | 错误与调用要求 |
| --- | --- | --- |
| request_read / fpp_request_read(char *destination, fpp_i32 capacity) | 将本次 UTF-8 请求复制到 guest；capacity 为字节容量，返回字节数，不添加 NUL | 容量不足返回 -2，可处理；其他错误 -1。每次入口最多读 16 次，容量至多 256 KiB，范围必须在 guest memory 内 |
| response_write / fpp_response_write(const char *json, fpp_i32 length) | 立即复制完整响应，成功返回 length | length 必须为 1–262144 字节；无效指针、重复写或超限返回 -1 并使调用失败。每次入口恰好提交一次响应；之后宿主校验 UTF-8 与 JSON 对象 |

数据包无 module 时完全不使用这些导入。有模块时至少需要 response_write；request_read 可省略，但通常节点需要读取请求。读取负返回值后不要解析未填满的缓冲区；不得返回 guest 指针或把输出路径当作响应。

### 四个业务导出

所有业务入口精确签名为 **void(void)**。可导出 memory，函数名只允许下表四个；禁止 _start、_initialize、__wasm_call_ctors、__post_instantiate 和其他业务函数导出。每次调用是新实例，不能依赖全局变量跨轮保存状态。

| 入口 | 何时调用、请求 | 完成响应与失败条件 |
| --- | --- | --- |
| Basic_info | 有 module 必需；启用/元数据自检时请求含 api_version、plugin_id、host 与 settings | 直接返回 Basic_info 对象；规范化后必须与完整清单一致，否则 metadata_mismatch |
| Node_info | 声明节点时必需；元数据请求同上 | 严格单键 {"nodes":[...]}，节点集合与完整清单一致；重复、增删或字段不同均失败 |
| Node_editor_add | 可选；编辑器请求另有 node_id、设计阶段 file_context | 严格单键 {"fields":[...]}，字段与该节点清单语义一致；不能动态加字段或扩大范围。缺失导出/陷阱时编辑器保留清单表单 |
| Node_execute | 要执行节点就必须实现；请求含节点、参数、媒体及上下文 | 返回下文媒体操作、错误或声明允许的无产物；也可返回 host_request 续调。缺失导出在执行时失败 |

只有 Node_execute 允许文件、网络或媒体分析续调；元数据请求及编辑器不能发起这些请求，也不取得可执行分析绑定。Basic_info/Node_info 检查不授予权限。

~~~c
#include "ffmpegpp_plugin.h"
#include "manifest.generated.h"
FPP_EXPORT(Basic_info) void Basic_info(void) {
    FPP_RESPOND_LITERAL(FPP_BASIC_JSON);
}
FPP_EXPORT(Node_info) void Node_info(void) {
    FPP_RESPOND_LITERAL(FPP_NODES_JSON);
}
FPP_EXPORT(Node_editor_add) void Node_editor_add(void) {
    FPP_RESPOND_LITERAL(FPP_EDITOR_JSON);
}
~~~

manifest.generated.h 由 builder 从当前清单生成；FPP_EDITOR_JSON 固定包含**首节点**字段，适合单节点示例，并不按 node_id 自动分派。多节点可省略 Node_editor_add，或自行返回对应节点的完整字段；Media Toolkit 采用省略方式。此片段仅展示单节点元数据导出。

### 宿主语言与 locale

每个入口的 host.language 是基础语言，host.locale 是完整规范化标签；设置中的“插件语言”覆盖存在时使用该值，否则跟随界面语言。例如 {"language":"zh","locale":"zh-Hant-TW"}。非法提供值回退 en。宿主覆盖同名调用方值；一次逻辑调用及续调固定使用首轮语言，下次独立调用才观察设置变化。旧宿主可能不提供，guest 应有默认文案。

## 请求上下文与结果

### Node_execute 请求

~~~json
{
  "api_version":1, "plugin_id":"org.ffmpegpp.examples.audio-gain",
  "node_id":"audio_gain", "schema_version":1,
  "params":{"decibels":-6}, "settings":{},
  "media_type":"audio", "input_media_type":"audio", "output_media_type":"audio",
  "host":{
    "api_version":1, "operations":["media.copy","audio.volume","video.flip","video.scale"],
    "language":"zh", "locale":"zh", "capabilities":["settings.v1","file_context.v1"]
  },
  "file_context":{"schema_version":1,"phase":"execute","source":null,"input":null}
}
~~~

上例的 operations/capabilities 是形状示意，使用时读取本次实际列表；执行期真实当前输入存在时会有 input 元信息。媒体三个字段由宿主真实节点声明确定：media_type 保留为输入类型以兼容旧 guest，input_media_type 与其一致，output_media_type 为声明输出类型。params 根据实时字段校验并补默认值；图快照不能覆盖它。settings 由管理器注入，与 params 分离。

### file_context

顶层 file_context 仅提供元信息，不含源/输出绝对路径，不提供媒体字节读取。使用它声明 file_context.v1。

| 字段 | 类型与意义 |
| --- | --- |
| schema_version、phase | 整数 1；phase 为 design 或 execute |
| source、input | 原始导入文件/本次节点当前输入的 metadata，未知则 null |
| metadata.name、extension | 文件 basename；不带点的小写扩展名或 null，可含实际 Unicode/空格 |
| metadata.media_type | 成功探测后的 video/audio/image 或 null，不把图声明当成探测事实 |
| metadata.size_bytes | 实际 stat 的非负整数或 null；设计期可能来自缓存 |
| metadata.duration_seconds | 成功探测的有限正时长或 null；零时长也保持未知 |
| metadata.width、height | 成功探测的正整数或 null |
| metadata.video_codec、audio_codec | 成功探测的编码名或 null |
| metadata.provenance | source 或 current，区分原始媒体和当前输入 |

设计期没有文件时 source/input 均为 null；有原始缓存时可提供 source，未实际执行的中间输入仍未知。执行、重试和循环每次重新 stat/probe，失败的元信息保持 null；当前输入缺失是执行错误，不伪造为零时长或无产物。

### 最终响应

Node_execute 完成时选择一种结果；host_request 只表示中间续调。

| 结果 | 形状、意义与错误 |
| --- | --- |
| 媒体操作 | 下节 operation 对象；宿主校验后执行，路径由任务系统绑定 |
| guest 错误 | 严格单键 {"error":"说明"}；非空白、无 NUL、至多 2048 字符，终止为 guest_error，不启动媒体处理 |
| 成功无产物 | 严格单键 {"output":{"status":"none","reason":"不需要生成结果"}}；仅 output_policy=optional 可用，reason 非空白、无 NUL、至多 2048 字符 |

无产物不透传源文件，也不把旧目标路径当作本次产物。依赖它的数据支路停止，独立支路继续；循环前轮已发布的本次真实产物保留。required 节点、空 JSON、缺 operation、零字节/丢失文件、取消或 FFmpeg 错误均不能当作 none。

## 五个媒体 operation

下列结果均无需 file.read/write 授权；它们处理的是宿主管理的媒体。guest 只生成计划，本次 host.operations 和实时媒体类型仍决定是否可执行。旧四种操作要求输入与输出同类型。

| operation | 请求结果示例 | 字段、宿主行为与错误 |
| --- | --- | --- |
| media.copy | {"operation":"media.copy"} | 不需要额外参数；复制当前媒体。跨媒体类型拒绝 |
| audio.volume | {"operation":"audio.volume","decibels":-6} | 仅 audio → audio；decibels 是 -60..12 的有限数值，含端点；转为 volume 音频滤镜，越界或错误媒体拒绝 |
| video.flip | {"operation":"video.flip","axis":"horizontal"} | 仅 video → video；axis 为 horizontal/vertical，分别转为 hflip/vflip；其他值拒绝 |
| video.scale | {"operation":"video.scale","width":1280,"height":720} | 仅 video → video；width/height 为 1..16384 整数；转为 scale，非整数/越界拒绝 |
| ffmpeg.execute | {"operation":"ffmpeg.execute","arguments":["-af","volume=-6dB"]} | 严格只含 operation、arguments；本次后端必须开放此操作。可以跨媒体，参数按下面语法校验；不支持或非法参数拒绝 |

旧四种分支当前主要校验需要的参数，未统一执行“仅这些键”检查；作者仍只输出文档字段，不能用额外键获得行为。ffmpeg.execute、error、output 和 host_request 则明确严格检查结构。成功返回操作 JSON 不保证 FFmpeg 执行成功，实际编码器、输入媒体及资源仍可能报错。

### ffmpeg.execute 能力对象

host.ffmpeg 仅在后端有效开放时存在，含 api_version=1、options、filters 和下列正整数上限：max_arguments≤128、max_argument_bytes≤8192、max_total_argument_bytes≤32768。arguments 是字符串数组，非空字符串按 UTF-8 字节计数，禁止控制符/NUL；它不是完整命令行。不能传输入、输出、第二输入、任意 shell、文件加载滤镜或协议 URL。

resource_limits 可由旧后端整体省略；若提供必须严格包含三个正整数：max_wall_time_sec≤600、max_output_bytes≤536870912、max_buffered_media_bytes≤268435456。缺键、额外键、null、非整数或超限会使宿主撤回 ffmpeg.execute。它们分别约束媒体墙钟、输出字节和需缓冲媒体的准入，不承诺全平台绝对 RSS。

options/filters 是**语法允许列表**，不是 FFmpeg 二进制功能探测。即使列表包含某 encoder/filter，当前 FFmpeg 缺少实现时任务仍失败；插件应以本次列表做能力预检并处理执行错误。

### 当前输出选项

| 选项 | 值和边界 |
| --- | --- |
| -c:v、-c:a | 下方各自编码器白名单 |
| -b:v、-b:a | 1..1,000,000,000 bit/s；正数格式可带至多三位小数及 k/K/m/M 后缀 |
| -crf、-q:v | 有限数值，分别 0..63、1..100 |
| -preset、-pix_fmt | 下方固定枚举 |
| -r | 0.01..1000 的帧率，或分子分母各 1..1,000,000 的整数分数 |
| -ar、-ac | 采样率整数 8000..384000；声道整数 1..32 |
| -frames:v | 整数 1..10,000,000；图像输出只能为 1 |
| -t、-ss | 秒数，分别 0.001..2,678,400 与 0..2,678,400 |
| -map | 当前输入 0:v/0:a（可带 0..99 流索引、可选 ?）或当前图的 [label]；最多 16 项 |
| -vf、-af、-filter_complex | 下方受限滤镜语法，complex 不得与 vf/af 混用 |
| -f | 仅下方单文件音频/视频 muxer；图像不能指定此选项 |
| -an、-vn、-shortest | 无值旗标；不得禁用所需输出流，例如音频输出不能 -an |

除 -map 外拒绝重复选项。当前编码器、格式枚举如下；选择后还须当前 FFmpeg 实际支持：

- 视频编码器：copy、libx264、libx265、libvpx、libvpx-vp9、libaom-av1、libsvtav1、h264_nvenc、hevc_nvenc、av1_nvenc、h264_amf、hevc_amf、av1_amf、h264_qsv、hevc_qsv、av1_qsv、h264_mediacodec、hevc_mediacodec、mpeg4、mpeg2video、ffv1、png、mjpeg、bmp、tiff、libwebp、gif。
- 音频编码器：copy、aac、libmp3lame、libopus、flac、libfdk_aac、ac3、eac3、pcm_s16le、pcm_s24le、pcm_s32le、pcm_f32le、libvorbis、vorbis、wmav2。
- preset：ultrafast、superfast、veryfast、faster、fast、medium、slow、slower、veryslow、placebo、default、hp、hq、bd、ll、llhq、llhp、lossless、losslesshp、speed、quality、balanced。
- pix_fmt：yuv420p、yuv422p、yuv444p、nv12、nv21、yuv420p10le、yuv422p10le、yuv444p10le、p010le、rgb24、bgr24、rgba、bgra、gray、gray16le。
- 视频 muxer：mp4、mov、matroska、webm、avi、mpegts、mpeg、ogg；音频 muxer：wav、mp3、flac、ogg、opus、adts、ipod、mp4、matroska。

### 当前滤镜与语法

| 用途 | 允许的名称 |
| --- | --- |
| 视频 | null、scale、crop、pad、hflip、vflip、transpose、rotate、format、eq、hue、setsar、setdar、fps、trim、setpts、split、overlay、fade、unsharp、boxblur、gblur、hqdn3d、yadif、bwdif、reverse |
| 音频 | anull、volume、atempo、atrim、asetpts、afade、aformat、aresample、loudnorm、dynaudnorm、highpass、lowpass、equalizer、bass、treble、acompressor、agate、alimiter、asplit、amix、amerge、areverse |
| 音频可视化 | showwavespic、showspectrumpic；只能用于 filter_complex |

最多 64 个滤镜节点。图只接受受限冒号选项与表达式，例如 scale=iw/2:ih/2；不支持引号、反斜线转义、空白、@ 实例名或从文件加载选项。复杂链只能由本次绑定输入的 0:v、0:a 等标签起始，输出标签须在本图定义；split/asplit 最多 16 路。滤镜名通过还不够，选项、媒体类型、标签及资源准入仍会校验，helper 的预检不代替它们。

例如音频转单张波形可返回：

~~~json
{"operation":"ffmpeg.execute","arguments":["-filter_complex","[0:a]showwavespic=s=1280x720:colors=cyan[wave]","-map","[wave]","-frames:v","1"]}
~~~

实时声明须为 audio → image，后端列表须包含这些选项和 showwavespic。跨媒体默认输出后缀为 WAV、MKV、PNG；同类型保留宿主规则，图像强制单帧，后缀按图像格式归一并避让已有文件。长媒体、反转或整体可视化还可能受缓冲准入拒绝。

## 可选宿主 I/O

只有 Node_execute 可通过两个 ABI 导入间接请求以下 **3 个 method**，不是直接读写源媒体或调用任意后端 action。先在清单声明，再由用户勾选授权；元数据自检不允许续调。

### 续调信封

首次 guest 返回**严格两个键**：

~~~json
{"host_request":{"id":"read-cache","method":"file.read","path":"cache/value.txt"},
 "continuation":{"stage":"after-read"}}
~~~

id 为 1–128 字符字符串，同次逻辑调用不得重复；method 为下面的固定名称。continuation 必须存在，其值是受 JSON/大小限制的可序列化状态，宿主原样带回；不保证它是对象，不会执行其中内容。每次重新实例化同一入口，原始参数、设置、语言和宿主能力快照保持不变，并附上：

~~~json
{"continuation":{"stage":"after-read"},
 "host_response":{"id":"read-cache","ok":true,
                  "result":{"content_base64":"b2s=","bytes":2}}}
~~~

失败响应形如 {"id":"read-cache","ok":false,"error":"说明"}，**没有 error_code 字段**。guest 必须先检查 ok，再读取 result。普通权限、路径和格式错误可被 guest 处理；timeout、host_budget、cancelled 终止整轮，不再续调。

### file.read

| 项目 | 实现契约 |
| --- | --- |
| 请求字段 | 只允许 id、method、path；method=file.read，path 是 1–240 字符的合法插件相对文件路径 |
| 权限 | permissions.files.read=true 且本次已授予 files.read |
| 范围 | 当前插件私有 data，不是包资源、源媒体、输出或任意本地路径 |
| 成功 result | content_base64 为内容 Base64；bytes 为解码字节数 |
| 失败 | 未授权、文件不存在、不安全路径、符号链接或读取失败返回 ok=false；超内容预算终止 |
| 示例 | {"id":"r1","method":"file.read","path":"cache/value.txt"} → {"id":"r1","ok":true,"result":{"content_base64":"b2s=","bytes":2}} |

### file.write

| 项目 | 实现契约 |
| --- | --- |
| 请求字段 | 只允许 id、method、path、content_base64；path 同上，content_base64 可为空 |
| 权限 | permissions.files.write=true 且已授予 files.write；读取是另一权限 |
| 范围 | 当前插件私有 data 内，允许创建父目录，写入仍受路径、文件数、总量及活动状态检查 |
| 成功 result | {"bytes":解码后的写入字节数} |
| 失败 | 未授权、不安全路径、无效 Base64 或写入错误返回 ok=false；整轮预算耗尽或取消终止 |
| 示例 | {"id":"w1","method":"file.write","path":"cache/value.txt","content_base64":"b2s="} → {"id":"w1","ok":true,"result":{"bytes":2}} |

### http.get

| 项目 | 实现契约 |
| --- | --- |
| 请求字段 | 只允许 id、method、url；url 为 1–4096 字符的 HTTPS URL，有主机，无凭据、fragment 或反斜线 |
| 权限 | permissions.network 列出其精确 origin，且已授予 network:该origin；按协议、主机、端口匹配 |
| 行为 | GET，不接收任意请求头/请求体，不发环境 Cookie 或 AI Key，不跟随重定向，不自动解压响应 |
| 成功 result | status 为 HTTP 状态；content_base64 为原始内容；content_type 至多 256 字符 |
| 失败 | 未授权、非法 URL、3xx 或网络错误返回 ok=false；超大小/时间预算终止。4xx/5xx 可作为 ok=true 的 HTTP 结果返回，guest 要自行检查 status |
| 示例 | {"id":"h1","method":"http.get","url":"https://api.example.org/status"} → {"id":"h1","ok":true,"result":{"status":200,"content_base64":"b2s=","content_type":"text/plain"}} |

api.example.org 是文档占位地址，不承诺存在服务。http.get 不能代替一般的 API 客户端：没有 POST、自定义 Authorization 或任意重定向能力。

### I/O 与时间预算

单次内容在 Base64 编码前最多 128 KiB，整轮读/写/下载累计最多 2 MiB，最多 16 个不同请求 ID。私有 data 总量最多 16 MiB、256 文件。重复 ID 即使操作失败也不能重用。

整轮 time_ms 预算累计 guest 执行时间及宿主 I/O/续调处理，不因新实例重置。当前原生后端单独限制队列 10 秒、准备 5 秒和回复传输；可信 guest_us 用于累计 guest 时间，旧后端没有此元数据时采用保守的等待墙钟计量。文件/网络超时与取消不会通过再起一个实例获得新预算。

## 受限媒体分析续调

本节是 media_analysis.v1 / media.analyze 的 reference。完整闭合结构见 [SDK Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/media-analysis.schema.json)与[公开 Schema](/schemas/plugin-media-analysis.schema.json)；开发步骤见[分析后生成计划](./development.md#先分析当前输入再生成计划)。format_version、api_version 继续为 1，不增加 Wasm import/export，也不增加第六个 operation。使用包声明 required_capabilities=["media_analysis.v1"]，app_version 使用 >=6.0.0-beta3 <7.0.0；旧包无需修改。

### 动态分析能力

仅在宿主实现、有效后端能力、可信回调和当前输入绑定同时存在时，Node_execute 的 host.capabilities 含 media_analysis.v1，且 host.media_analysis 提供下列严格对象；缺一即不可请求。管理器覆盖调用方的同名 JSON，设计期 file_context、图快照或 guest 状态不能提供绑定。

~~~json
{"api_version":1,"analyzers":["loudness","silence","crop"],"limits":{"max_wall_time_ms":120000,"max_total_wall_time_ms":240000,"max_requests":3,"max_request_bytes":4096,"max_response_bytes":16384,"max_total_response_bytes":49152,"max_media_duration_seconds":14400,"max_crop_samples":12}}
~~~

api_version 必须是整数 1，analyzers 是 1–3 个去重的固定名称，limits 严格含示例八键，均为不大于示例的正整数，max_crop_samples 至少 3。累计墙钟/回复上限不小于对应单次上限。缺键、null、未知字段、错误类型或版本使整个新对象不可用，旧 operation 独立协商。

后端确认配置的 FFmpeg/FFprobe 可运行，并探测 loudnorm JSON、silencedetect、cropdetect 的 skip=0/round=2/reset_count=1 与单帧取样；三秒/1 MiB 总探测预算内失败就省略 analyzer，无 analyzer 则省略对象。工具路径或配置变化撤销缓存及旧调用。host.ffmpeg 的滤镜列表只是输出语法允许列表，不能替代这项真实探测；guest 仍须同时检查最终 operation、选项与滤镜。

### 请求与输入

外层严格仅 host_request、continuation；host_request 严格仅 id、method、analyzer、stream、options，字段全部必需。每次一个请求，不能批量或嵌套。

~~~json
{"host_request":{"id":"analysis-loudness","method":"media.analyze","analyzer":"loudness","stream":{"type":"audio","index":0},"options":{"target_i":-16,"target_tp":-1.5,"target_lra":7,"dual_mono":false}},"continuation":{"stage":"after-loudness"}}
~~~

id 匹配 ^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$，与三个旧 I/O method 共用同轮唯一 ID 集合，失败也登记。stream 严格仅 type/index，index 为同类型内零起始整数 0..15，对应 0:a:index 或 0:v:index；不是容器绝对流号。loudness/silence 只用 type=audio，可分析真实 audio/video 输入的选定整轨所有声道；crop 只用 type=video，真实输入必须是 video，不接受 attached_pic。缺指定流是 analysis_stream_missing。

输入固定为本节点本轮当前输入，可以是上游产物。宿主不向 guest 提供路径、媒体字节或日志；path/input/output/url/command/arguments/filter/action/timeout/limits 等额外键均拒绝，藏在 options 也无效。只接受安全本地单输入普通文件，不接受 image、列表、网络、设备或播放清单。所有新对象拒绝重复键、NUL、非有限数、bool 冒充 number、数字字符串、null（明确允许的响应除外）和未知字段。

已探测时长 D 必须有限且 0<D<=14400 秒或后端更小限制。未知时长/空轨/超长直接失败，不把前段结果称为整轨测量。音频采样率 8000..384000、声道 1..32；有效视频尺寸每边 2..16384、总像素<=67108864。音频以首采样归零，视频采样点相对选定轨归一化起点；容器 start_time 由原生换算。

| analyzer | options 全部必需字段及范围，均包含端点 | 默认 |
| --- | --- | --- |
| loudness | target_i number -70..-5；target_tp number -9..0；target_lra number 1..50；dual_mono bool | -16 LUFS、-1.5 dBTP、7 LU、false |
| silence | threshold_db number -80..-20；min_silence_seconds number 0.05..2 | -45 dBFS、0.25 秒 |
| crop | black_threshold number 0..0.25；sample_count integer 3..12，且<=host.max_crop_samples | 24/255、6 |

### 成功、无结果和失败

续调仍带首轮请求快照，加 continuation 和 host_response。成功 host_response 严格仅 id、ok=true、result；失败严格仅 id、ok=false、error，没有 error_code。所有 result 严格仅 api_version=1、analyzer、stream、status、reason、data；analyzer/stream 必须对应请求。guest 先验 stage/ID/ok，再验结构与状态；ok=false 的 result 不存在，不能当作零测量。

~~~json
{"id":"analysis-loudness","ok":true,"result":{"api_version":1,"analyzer":"loudness","stream":{"type":"audio","index":0},"status":"ok","reason":null,"data":{"duration_seconds":8,"input_i":-23.45,"input_tp":-6.12,"input_lra":4.2,"input_thresh":-33.6,"target_offset":0.03}}}
~~~

上例是 synthetic 数值示意；实际第二遍必须使用本轮测量。loudness 处理完整音轨到 EOF，data 严格含 duration_seconds>0 及 input_i [-99,0]、input_tp [-99,99]、input_lra [0,99]、input_thresh [-99,0]、target_offset [-99,99]，全部有限 number。五测量分别写入 loudnorm 的 measured_I、measured_TP、measured_LRA、measured_thresh、offset；目标值与 dual_mono 仍来自同轮参数。linear=true 请求可行时线性处理，FFmpeg 的 LRA/峰值条件仍决定实际模式。

| analyzer / 状态 | reason 与 data | 示例业务 |
| --- | --- | --- |
| loudness / no_result | reason=non_finite_measurement 或 measurement_out_of_range，data=null；不能 clamp、写零或透传 inf/NaN 字符串 | 返回 guest error，不回退单遍；非有限测量本身不能额外断言 all_silent |
| silence / ok | reason=null，data 严格含 duration_seconds=D、leading_silence_seconds=L、trailing_silence_seconds=D-R、trim_start_seconds=L、trim_end_seconds=R；0<=L<R<=D | atrim=start=L:end=R,asetpts=PTS-STARTPTS；L=0/R=D 时 media.copy |
| silence / all_silent | reason=null，同五键，leading/trailing 均 D，两个 trim_* 均 null | 返回 guest error，不能产生零时长媒体 |
| crop / ok | reason=null；data 严格含 duration_seconds、width、height、x、y、w、h、samples_requested、samples_valid，除时长外均整数 | crop=w:h:x:y，仅映射首视频和可选首音轨，音频 copy |
| crop / no_result | reason 为 insufficient_samples、no_black_borders、unsafe_crop 之一，data=null | 返回 media.copy，产生真实副本 |

silence 用所有声道联合静音语义，只有从零开始及持续到 EOF 的合格静音会裁掉，内部停顿保留；不足 min_silence_seconds 的安静段不形成边界。首尾只能在最多一个采样精度内归一到 0/D，EOF 未闭合尾静音在 D 关闭。

crop 的 N 个取样时刻为 D*(i+0.5)/N。每点 seek 后取第一帧，最多一帧，实际 PTS 去重；至少 max(3,ceil(N/2)) 个有效内容样本。取所有有效范围的包围矩形，左上向下、右下半开边界向上对齐偶数，使用 autorotate 后尺寸。x/y>=0、w/h>=2、四者偶数、范围不越帧、面积至少全帧 25%，且确实移除至少 2 像素边界。样本不足先 insufficient_samples；包围全帧再 no_black_borders；其余不安全几何为 unsafe_crop。它只对实际取样帧保守，不能保证未采样瞬间无内容。

~~~json
{"id":"analysis-silence","ok":false,"error":"analysis_stream_missing"}
~~~

| 错误标记 | 条件与续调 |
| --- | --- |
| invalid_host_request | 未知键、类型/范围/组合错误；合法 Node_execute 有可关联 ID 时可失败续调，入口/外层/ID 损坏则终止 |
| analysis_unavailable | 没有有效协商或可信绑定；必需能力在执行前缺失先以 capability_unavailable 拒绝 |
| analysis_unsupported | analyzer 不在当前有效列表，或滤镜/选项在工具变化后消失 |
| analysis_unsupported_media_type | 不接受的真实媒体类型 |
| analysis_invalid_input | 输入不是安全、存在且可读的普通本地文件 |
| analysis_stream_missing | 选定音频/视频流不存在或选择封面 |
| analysis_unsupported_input | 时长、采样率、声道、尺寸等准入失败或动态尺寸 |
| analysis_failed | 损坏、解码非零退出或工具异常，不返回部分测量 |
| analysis_invalid_measurement | 缺字段、坏数字、事件逆序/越界或坏几何 |
| analysis_timeout / host_budget | 单次或累计分析超时 / 次数、重复 ID、大小超限；取消原生工作并终止整轮，不再续调 |
| host_timeout / invalid_response | 传输失败、错 ID/字段/类型/结构；终止整轮，不把坏数据交给 guest |
| cancelled、node_disabled、stale_invocation 等 | 生命周期失效，终止整轮，晚到成功丢弃 |

前九项普通失败可返回安全 ASCII error 标记（<=64 字节），不带原生路径或日志。任何回退先由宿主复核活动状态与预算；不能把终止错误吞成 media.copy。

### 分析预算与 SDK API

| 项目 | 同轮上限 |
| --- | --- |
| 全部 host_request / 分析请求 | 共享 16 个唯一 ID / 分析最多 3 次，失败也消耗 |
| 单次 / 累计分析墙钟 | 120000 / 240000 ms，包含队列、probe、seek、解码、等待、捕获、解析和校验；暂停仍计时 |
| host_request / continuation | 紧凑 UTF-8 4096 / 8192 字节，深度<=16 |
| host_response / 累计回复 | 紧凑 UTF-8 16384 / 49152 字节，失败也计入 |
| 原生捕获 / 持久解析状态 | 同次全部子进程 stdout+stderr 合计16 MiB / 64 KiB，最多12样本摘要；截断直接失败 |

宿主取单次限制与剩余累计限制的最小值，不足 1 ms 不派发。分析区段独立于旧 time_ms，guest、一般续调和三个 I/O 仍累计原预算；新实例、ID、暂停/恢复或分析内重试不重置账本。最终媒体任务仍受600秒/512 MiB输出/256 MiB已知缓冲准入限制。细节见[安全 reference](./security.md#媒体分析绑定与累计预算)。

[ffmpegpp_media_analysis.h](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/include/ffmpegpp_media_analysis.h)提供以下 freestanding C/C++ API，不使用 libc/WASI、动态分配或新 ABI：

| API | 成功结果与使用 |
| --- | --- |
| fpp_media_analysis_capabilities_init(root, out) | FPP_JSON_OK；out 保存 api_version、analyzers 借用 view 与八个整数限制；同时检查 host.capabilities |
| fpp_media_analysis_supports(caps, analyzer) | 1/0；逐项检查当前 analyzer |
| fpp_media_analyze_loudness(out, capacity, id, stream_index, target_i, target_tp, target_lra, dual_mono, stage, out_length) | 完整两键续调信封；dual_mono 仅 int 0/1 |
| fpp_media_analyze_silence(out, capacity, id, stream_index, threshold_db, min_silence_seconds, stage, out_length) | 完整 silence 请求 |
| fpp_media_analyze_crop(out, capacity, id, stream_index, black_threshold, sample_count, stage, out_length) | 完整 crop 请求；调用方另查后端更小 sample 上限 |
| fpp_media_analysis_response_init(root, expected_id, expected_analyzer, expected_stream_index, out) | 校验关联、状态与测量；out.ok=0 时仅 error 可读，result/data 是无效 view |
| fpp_media_analysis_decimal(out, capacity, number, out_length) | [-1000000,1000000] 内有限数字的普通十进制，四舍五入到9位小数，不使用 locale/指数 |

除 supports 外成功返回 FPP_JSON_OK，失败为既有负错误码；writer 失败把 out_length 置0，不能 response_write 部分缓冲。capacity/length 以 UTF-8 字节计，writer 长度不含便利 NUL；decimal 的 capacity 包含 NUL。stage 为1..64字节无控制符字符串。所有 fpp_json_value 借用调用方解析缓冲区，不能超出其生命周期；crop 调用方还应检查 samples_requested 等于本次请求的 N。Schema 描述闭合类型/范围，UTF-8字节、跨字段等式、累计预算和几何关系仍由宿主/helper 校验，标准 JSON Schema 不能替代它们。

## 数据贡献接口

数据贡献不返回 Wasm 请求/响应；它们是 manifest 中的 5 类声明。解析失败拒绝包或导入，资源读取/解码失败拒绝应用；成功表示预览、选择或导入完成，不表示模型服务可用。纯数据包可以省略 module 和 Node_info，不要求 Wasm 后端在线。

### 主题预设

Qt 桌面端统一使用[莫奈配色](./contributions.md#qt-莫奈配色)，跨端预设 ID 沿用 `material`。Qt 接受双种子色、明暗与纯黑模式、语义颜色、圆角、字体、动画开关和画布背景，完整字段见 [Qt 主题与语言](./qt-capabilities.md#主题与语言)。壁纸、任意样式表、移动材质参数及未接入的数据贡献会被拒绝。普通配色无需声明额外能力。

Qt 只更新声明的设置。只改明暗或画布时，已保存的颜色和开关保持不变。`theme_color` 会自动启用自定义配色，除非同时声明 `use_theme_color: false`。关闭开关会保留颜色，以便之后重新启用。`theme_color2` 控制首页配置卡片的强调色，在 Android 上用作渐变终点。设为 `null` 只会清除次色。预览与应用使用同一套明度计算，窗口、面板、按钮和焦点会从种子色生成不同色阶。桌面端使用 CIELAB 计算色阶，与 Android 系统色板可能略有不同。

在 Qt 中，`canvas_bg: global` 会在应用时将画布背景设为本次选择的界面模式。之后更改界面模式不会联动画布。「恢复默认配色」会清除保存的种子色，恢复启动时读取的系统强调色，保留明暗模式和画布背景。

以下结构、扩展字段表和壁纸说明保留 Flutter `main` 与共享 SDK 的协议范围。Qt 应先按上方链接核对所接受的字段。

manifest.themes 的每个对象只接受 kind、schema_version、id、name、values、wallpaper：kind=ffmpegpp.theme，schema_version=1。id 为至多 128 字符稳定标识，匹配 ^[A-Za-z0-9][A-Za-z0-9._:-]*$；name 为至多 128 字符非空字符串或 1–32 项 locale 名称映射，禁止控制符。名称按完整 locale、父标签、en、首项回退。

values 最多 64 项，无 wallpaper 时至少一项；只允许下表，非法颜色、范围或未知键拒绝：

| 字段 | 值 |
| --- | --- |
| theme_preset | material / liquidGlass / frosted / miuix |
| card_material | liquidGlass / transparentLiquidGlass / frosted / solid |
| use_theme_color、glass_follow_theme、border_enabled、dark_mode、disable_animations、use_dynamic_color、nav_auto_hide、mobile_nav_hide_labels | bool |
| font_size | 有限数值 12..24 |
| font_weight_index、font_weight | 整数 0..4；后者为兼容别名，同时给出必须相同 |
| font_family | 非空、至多 120 字符、无控制符；使用宿主已有字体 |
| mobile_nav_placement、mobile_bottom_action_side | 前者 auto/bottom/left/right，后者 left/right |
| theme_color、theme_color2 | #AARRGGBB，AA 必须 FF。theme_color2 可用 null 清除次色 |
| border_color | #AARRGGBB |
| card_style、nav_style、pill_style、menu_style | theme / liquid / blur / gray |
| glass_effect | liquid / blur / none |
| dropdown_appearance | theme / liquid / frosted / highlight / gray |
| selection_indicator_style | theme / liquid / blur / outline |
| settings_glass_mode | follow / frosted / solid |
| mobile_theme | follow / miuix |
| canvas_bg | global / gray / black / white |
| background_opacity、card_opacity、glass_clarity、glass_light_pos | 0..1 |
| glass_blur、glass_highlight、glass_edge、theme_tone、border_width | 分别 0..30、0..1.6、0..2、0..0.8、0.5..4 |

旧 glass/border/style 控件归一到完整主题预设，预览 normalizations 记录声明值与有效值；这些键不是任意微调渲染器的稳定接口。用户确认后应用宿主已有设置，不执行 shader 或安装字体。

~~~json
{"kind":"ffmpegpp.theme","schema_version":1,"id":"blue",
 "name":{"zh":"蓝色主题","en":"Blue"},
 "values":{"theme_preset":"material","theme_color":"#FF3870B8","use_theme_color":true}}
~~~

### 壁纸与移动主题

主题可选 wallpaper 只含 {"path":"assets/wallpaper.webp"}，声明 theme_wallpaper.v1。仅包内静态 PNG/JPEG/WebP；有壁纸时 values 可为空。builder 自动收集资源，实际包仍受单文件 8 MiB 先行限制；宿主再检查签名、格式、单帧、像素及解码，预算见[壁纸主题](./security.md#壁纸主题)。

预览只在内存，确认后写宿主持有的背景副本，禁用/卸载不会删除该副本。移动主题、透明度和导航选项只使用已有配置，不授予任意 AppConfig 写权限。

### AI 目录结构

manifest.ai_configs 的 envelope 只含 kind=ffmpegpp.ai-config、schema_version=1、bundle_id、可选 name、profiles。bundle_id 使用主题 id 的标识规则；name 与主题同规则，省略时显示 bundle_id。profiles 必需，1–64 项；每项严格为 {"source_id":"稳定ID","profile":{...}}，source_id 不重复，使用同类稳定标识规则。

| profile 字段 | 规则 |
| --- | --- |
| name、provider、api_url、models | 必需。名称至多 128 字符；provider=openai/anthropic；models 至多 1024 项，可空 |
| api_url | 至多 2048 字符，绝对 HTTPS 或 loopback HTTP；无凭据、查询、fragment、空白或目录穿越；不是插件 http.get 授权 |
| api_path | 可选，可空，至多 512 字符；非空以单个 / 开始，无主机、查询、fragment 或穿越 |
| use_responses_api | 可选 bool；true 只用于 openai |
| model、group | 可选，可空字符串，至多 256 字符；非空 model 必须是声明且启用的模型 |
| context_window、max_tokens | 可选整数，1..100,000,000 |
| temperature | 可选有限数值，0..2 |

| model 字段 | 规则 |
| --- | --- |
| id | 必需，非空白文本，至多 256 字符；同供应商不重复 |
| display_name、enabled | 可选，前者可空且至多 256 字符，后者 bool |
| capabilities | 可选，非空去重子集 chat/vision/tools/embedding/reasoning；缺省 chat |
| input_modalities、output_modalities | 可选，非空去重子集 text/image/voice；缺省 text。image 输入补 vision，vision 在未显式输入时补 image；显式缺 image 的 vision 拒绝 |
| context_window、max_tokens | 可选 null 或 1..100,000,000 整数 |
| temperature、top_p | 可选 null 或有限数值，分别 0..2、0..1 |

目录合计最多 4096 模型。api_key、api_keys、custom_headers、proxy_url 等非白名单字段拒绝，不能借目录读取或覆盖本机凭据。

~~~json
{"kind":"ffmpegpp.ai-config","schema_version":1,"bundle_id":"example-models",
 "profiles":[{"source_id":"demo","profile":{"name":"Example",
 "provider":"openai","api_url":"https://api.example.org/v1",
 "api_path":"/chat/completions","models":[{"id":"example-chat","capabilities":["chat"]}]}}]}
~~~

这是虚构服务。解析不发网络请求。用户预览后默认新增本机 UUID 配置并禁用，不切换当前供应商。合并须显式映射 source_id 到本机 profile，并保持协议、端点与请求方式一致，目标有自定义请求头/代理则不能合并；只添加缺失模型，保留已有设置与凭据。预览后本机配置变化会使旧计划失效，需要重新预览。

### 语言包

manifest.language_packs 的 envelope 只接受下表。使用 language_packs.v1；另在 languages 声明语言时也列 plugin_languages.v1。

| 字段 | 规则 |
| --- | --- |
| kind、schema_version | 固定 ffmpegpp.language、整数 1 |
| locale | 必需，规范化标签；同插件不能重复 |
| name | 必需，非空白名称，至多 120 字符，无 NUL |
| fallback | 可选 en/zh，默认 en |
| direction | 可选 ltr/rtl；省略时 ar/fa/he/ur/ps/dv/yi 的基础语言取 rtl，其余 ltr |
| strings | 必需，1–4096 个键值；键匹配 ^[A-Za-z][A-Za-z0-9_]{0,127}$，值为可空字符串，每项最多 8192 个 UTF-16 code unit，无 NUL；紧凑 UTF-8 JSON 总计最多 192 KiB |

~~~json
{"kind":"ffmpegpp.language","schema_version":1,"locale":"ja","name":"日本語",
 "fallback":"en","direction":"ltr","strings":{"navProjects":"プロジェクト","aiModelCount":"{n} 個のモデル"}}
~~~

keys 对应 AppStrings getter；aiModelCount、aiSearchResultsCount 使用 {n}，aiSearchingHint、aiNoSearchResultsHint 使用 {q}。缺 key 使用语言链及内置 fallback，空文本显示为空。规范形式合法但未知的 key 不会自动创造界面入口。多个插件提供相同 locale，按 pluginId 排序取首包，不将后包逐键混入。仅启用且验证的包进入语言目录；禁用后回退可用语言，部分硬编码 UI 仍使用内置文本。

### 图标包

manifest.icon_packs 只接受 kind、schema_version、id、name、icons，使用 icon_packs.v1。

| 字段 | 规则 |
| --- | --- |
| kind、schema_version | 固定 ffmpegpp.icon-pack、整数 1 |
| id | 必需，最多 64 字符，匹配 ^[a-z][a-z0-9_-]*$ |
| name | 必需，非空字符串或 1–32 项 locale 名称映射；每名称最多 120 字符，无控制符；按完整 locale/父标签/en/首项回退 |
| icons | 必需，1–128 项；键为不含 .svg 的 TablerGlyph 文件名，最多 64 字符，匹配 ^[a-z0-9]+(?:-[a-z0-9]+)*$；值为包内位图路径 |

~~~json
{"kind":"ffmpegpp.icon-pack","schema_version":1,"id":"small-icons",
 "name":"Small icons","icons":{"settings":"icons/settings.png"}}
~~~

仅静态 PNG/JPEG/WebP，不接受 SVG、GIF 或动画。每图最多 512 KiB、每边 1..1024 像素；每包按 icons 条目累计最多 4 MiB，同一路径重复引用重复计量。选择身份为 pluginId/pack.id；资源完成实际解码后才发布。可声明未来 glyph，当前未使用的键无效果；未覆盖、加载失败或禁用时用内置图标。

### Agent 技能包

manifest.skill_packs 使用 agent_skills.v1，严格 envelope 为 kind=ffmpegpp.agent-skills、schema_version=1、id、name、skills。

| 字段 | 规则 |
| --- | --- |
| 包 id、技能 id | 必需，最多 128 UTF-8 字节，匹配 ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$ |
| 包 name、技能 name | 必需，非空白，最多 256 UTF-8 字节 |
| skills | 必需，1–32 项，技能 id 不重复；每项只含 id、name、description、instructions |
| description | 可选，默认空，最多 4096 UTF-8 字节 |
| instructions | 必需非空白，每条最多 32 KiB，包内合计最多 128 KiB；所有文本禁 NUL |

~~~json
{"kind":"ffmpegpp.agent-skills","schema_version":1,"id":"media-review","name":"Media review",
 "skills":[{"id":"explain-plan","name":"解释处理计划","description":"先解释输出取舍",
 "instructions":"根据已知输入说明所选媒体流、输出格式和质量取舍。"}]}
~~~

包内不允许 enabled。用户确认后生成独立宿主副本，新项默认禁用；同 ID 已存在时保留旧项及其启用状态。宿主已安装副本总计最多 128 条、正文 128 KiB。启用仅将正文加入 AI 提示词，不执行脚本、不扩大工具权限；卸载来源插件不删除已导入副本。

设置还可单独导入技能 JSON、SKILL.md 或 ZIP。输入最多 2 MiB，ZIP 展开合计最多 2 MiB、256 条目、1–32 个 SKILL.md；单文档最多 40 KiB。只读取受限 frontmatter 和正文，不提取或执行伴随资源，未知 allowed-tools 等元数据不授予任何能力。这是数据导入入口，不是新的 Wasm host method。

## 权限、预算与依赖声明

~~~json
{"permissions":{"files":{"read":true,"write":false},"network":["https://api.example.org"]},
 "limits":{"memory_mb":16,"time_ms":1000,"fuel":1000000},
 "dependencies":[{"id":"org.example.base","version":">=1.0.0 <2.0.0"}]}
~~~

permissions 只接受 files/network；files 只接受 read/write，均默认为 false。network 默认 []，最多 32 个去重精确 HTTPS origin，不能带凭据、通配符、查询、fragment 或非空路径（末尾 / 会归一化）。授权键分别是 files.read、files.write、network:origin。声明不自动授权；禁用清除授予，升级后重新确认。

limits 三项为整数：memory_mb 默认 16、范围 1..64；time_ms 默认 1000、范围 1..5000；fuel 默认 1,000,000、范围 1..10,000,000。guest 请求不能提高预算。包大小、图像、I/O、原生队列/准备与媒体预算另见[安全说明](./security.md)。

dependencies 每项严格只有 id/version，分别使用插件 ID 和版本约束规则。启用时依赖必须已安装、启用、通过检查且版本匹配；自依赖、重复与循环拒绝，不会自动下载安装。安装新版本会禁用自己及受影响依赖方；回滚只恢复保留版本，没有 guest 迁移脚本。

## SDK C/C++ 函数参考

以下函数编译在 guest 内，不是额外 ABI。完整声明来自 SDK 3 个头文件；调用示例见 Audio Gain、Video Flip 和 Media Toolkit。除 bool 查询、void 初始化及长度函数外，JSON/计划 helper 通常返回 0 表示成功、负值表示错误；所有结果都应检查。缓冲区由调用方持有，不自动分配或扩容。

### ABI 封装与宏

| 名称 | 作用 |
| --- | --- |
| FPP_API_VERSION | 常量 1 |
| FPP_EXPORT(name)、FPP_IMPORT(name) | 标注允许的 export/import；不能用它们创造宿主实现不存在的符号 |
| fpp_request_read、fpp_response_write | 上文两导入的 C 声明，返回字节数/负数 |
| fpp_read_json(buffer,capacity) | 留一字节 NUL，读完整请求；返回长度/负数；容量不足时不解析部分 JSON |
| FPP_RESPOND_LITERAL(json) | 对字面量用 sizeof(json)-1 调 response_write；不要把动态 char* 当字面量 |
| FPP_HOST_LANGUAGE_PATH、FPP_HOST_LOCALE_PATH | host.language、host.locale |
| FPP_SETTINGS_PATH、FPP_HOST_CAPABILITIES_PATH | settings、host.capabilities |
| FPP_BASIC_JSON、FPP_NODES_JSON、FPP_EDITOR_JSON | builder 生成的清单元数据，不是宿主函数；依次为基础对象、完整节点集合和**首节点**字段，不自动分派编辑器节点 |

### JSON 读取与能力预检

fpp_json_doc 持有原始缓冲区视图，fpp_json_value 保存 doc/begin/end/type；原缓冲区须在视图使用期间有效。JSON helper 最大文档 256 KiB、深度 32、每数组/对象 256 项、字符串 65536 字节；这是 helper 自身边界，不等同于所有宿主清单数组上限。

| 函数 | 输入 → 输出/失败 |
| --- | --- |
| fpp_json_parse(doc,json,length) | 解析完整 UTF-8 文档为有界视图；非法 JSON、重复键、深度/项数等超限失败 |
| fpp_json_root(doc,out) | 取得根 value，不复制数据 |
| fpp_json_object_get(object,key,out) | 按直接对象键取值；类型不符/缺键失败 |
| fpp_json_lookup(root,path,out) | 点分对象路径，例如 params.decibels；不提供通用 JSONPath/数组下标语法 |
| fpp_json_array_length(array,out_length) | 取数组元素数 |
| fpp_json_array_at(array,index,out) | 取从 0 开始的数组元素；负数/越界失败 |
| fpp_json_get_bool(value,out) | 严格布尔值，输出 int |
| fpp_json_get_i64(value,out)、fpp_json_get_i32(value,out) | 读取对应位数的整数；小数/指数拼写不视作整数字面量，溢出失败 |
| fpp_json_get_number(value,out) | 有界十进制转换到有限 double；非数值或溢出失败 |
| fpp_json_get_string(value,out,capacity,out_length) | 解码 UTF-8 与转义，末尾加 NUL；capacity 包含 NUL，out_length 为解码字节数；无效 UTF-8、嵌入 NUL、容量不足失败 |
| fpp_json_string_equals(value,literal) | 字符串比较，返回 1/0 |
| fpp_host_capabilities_init(request,out) | 读取 request.host 的 API、operations、可选 ffmpeg 列表与上限；缺失或形状错误失败，不授予能力 |
| fpp_host_array_contains(array,name) | 列表成员查询，返回 1/0 |
| fpp_host_supports_operation(caps,name) | 查询本次 operations，例如 ffmpeg.execute |
| fpp_host_supports_ffmpeg_option(caps,name) | 查询本次 options，例如 -af |
| fpp_host_supports_ffmpeg_filter(caps,name) | 查询本次 filters，例如 loudnorm |

### JSON writer

fpp_json_writer 保存 buffer/capacity/length/error/depth/root_done 及内部容器栈；最大嵌套深度 32。writer 不自动追加 NUL，finish 输出长度供 response_write 使用。首个错误会保留，不应继续提交不完整缓冲区。

| 函数 | 作用 |
| --- | --- |
| fpp_json_writer_init(writer,buffer,capacity) | void 初始化；无效缓冲区在 writer.error 记录错误 |
| fpp_json_writer_begin_object(writer)、fpp_json_writer_begin_array(writer) | 开始根或当前容器值 |
| fpp_json_writer_key(writer,key) | 对象内写 key 并等待一个值，正确转义 UTF-8 |
| fpp_json_writer_string(writer,value) | 写 NUL 结尾的 C 字符串并转义；无效 UTF-8/过长失败 |
| fpp_json_writer_i64(writer,value)、fpp_json_writer_i32(writer,value) | 写整数 |
| fpp_json_writer_number_literal(writer,literal) | 写已验证 JSON 数字字面量，不接收任意 JSON 字符串 |
| fpp_json_writer_bool(writer,value)、fpp_json_writer_null(writer) | 写布尔值/null |
| fpp_json_writer_end(writer) | 关闭当前对象/数组；缺值或栈状态错误失败 |
| fpp_json_writer_finish(writer,out_length) | 要求完整且唯一根值、容器全部关闭；返回长度 |

### FFmpeg 计划 writer

fpp_ffmpeg_plan 持有 JSON writer、可选能力视图、参数计数/字节数及 active/closed 状态。默认上限 128 项、8192 字节/项、32768 字节总量；FPP_FFMPEG_MAX_ARGUMENT_LENGTH=16384 只是本地字符串扫描边界，不能放宽实际 8192 字节限制。

| 函数 | 作用与错误 |
| --- | --- |
| fpp_ffmpeg_plan_init(plan,buffer,capacity)、fpp_ffmpeg_plan_begin(plan,buffer,capacity) | 初始化 {operation:ffmpeg.execute,arguments:[...]}；begin 是别名 |
| fpp_ffmpeg_plan_set_capabilities(plan,caps) | 必须在添加参数前设置本次能力；未开放操作/无效列表失败，可降低上限不能提高 |
| fpp_ffmpeg_plan_add_argument(plan,argument)、fpp_ffmpeg_plan_add_arg(plan,argument) | 添加单个参数；add_arg 为别名，检查明显路径/协议、禁用选项及能力列表 |
| fpp_ffmpeg_plan_add_option(plan,option,value) | 添加一对选项和值；不得用它指定输入或输出 |
| fpp_ffmpeg_plan_add_filter(plan,filtergraph) | 为简单**视频** -vf 添加滤镜；音频 -af、复杂图使用 add_option |
| fpp_ffmpeg_filtergraph_supported(caps,graph) | 预检图中滤镜名；不是后端完整安全语法或资源校验 |
| fpp_ffmpeg_plan_write(plan,out_length)、fpp_ffmpeg_plan_end(plan,out_length) | 关闭数组与对象，得到 JSON 字节长度；end 是别名 |
| fpp_ffmpeg_plan_respond(plan) | 完成并经 response_write 提交；ABI 失败返回 FPP_JSON_E_HOST |

以下片段假定 root 已由当前请求解析，任一步返回负值时应写清晰 error 响应并退出：

~~~c
fpp_host_capabilities caps;
fpp_ffmpeg_plan plan;
char json[1024];
if (fpp_host_capabilities_init(&root, &caps) != FPP_JSON_OK ||
    fpp_ffmpeg_plan_init(&plan, json, sizeof(json)) != FPP_JSON_OK ||
    fpp_ffmpeg_plan_set_capabilities(&plan, &caps) != FPP_JSON_OK ||
    fpp_ffmpeg_plan_add_option(&plan, "-af", "volume=-6dB") != FPP_JSON_OK ||
    fpp_ffmpeg_plan_respond(&plan) != FPP_JSON_OK) {
    /* 在尚未提交响应时，返回自己的错误对象。 */
}
~~~

### 头文件内部辅助函数清单

头文件还定义以下 static inline 细节函数。列出用于对照完整头文件；插件业务应优先使用上面的结构化入口，不把这些解析内部状态当作新的宿主契约。

| 函数 | 当前用途 |
| --- | --- |
| fpp_json_is_ws、fpp_json_hex | 字符分类与十六进制值 |
| fpp_json_next_codepoint、fpp_json_next_text_codepoint | 从 JSON 字符串/普通 UTF-8 文本读取码点 |
| fpp_json_skip_ws、fpp_json_string_end、fpp_json_number_end | 定位词法边界 |
| fpp_json_string_equal、fpp_json_string_equal_literal | JSON 转义字符串比较 |
| fpp_json_parse_value、fpp_json_parse_object、fpp_json_parse_array | 递归校验值、对象和数组 |
| fpp_json_value_type_at | 从视图偏移识别类型 |
| fpp_json_writer_fail、fpp_json_writer_put、fpp_json_writer_prepare_value | 记录错误、写单字节和管理 writer 状态 |
| fpp_ffmpeg_text_length、fpp_ffmpeg_forbidden_option、fpp_ffmpeg_has_protocol、fpp_ffmpeg_value_safe | 字符串长度、明显禁用项及路径/协议预检 |
| fpp_ffmpeg_is_negative_number、fpp_ffmpeg_plan_append、fpp_ffmpeg_filter_name | 负数字面量、内部追加与提取滤镜名 |

JSON helper 错误常量：FPP_JSON_OK=0；FPP_JSON_E_INVALID=-1（无效输入）、E_TYPE=-2、E_NOT_FOUND=-3、E_OVERFLOW=-4、E_LIMIT=-5、E_STATE=-6、E_ARGUMENT=-7、E_HOST=-8（后续各项均带 FPP_JSON_ 前缀）。查询返回 0/1；不要把 ABI 的“正字节数成功”与 helper 的“0 成功”混用。

## 应用内部 action 桥：不向 guest 开放

这四项记录宿主如何接入原生执行器，便于排障和维护；插件不能从 Wasm 调用它们，私有文件授权也不开放 module_path 或媒体路径。FFI/MCP 的其他命令不因此成为插件 API。

桥请求是应用产生的 {id,action,params}；id 为非空相关 ID。成功为 {id,success:true,data:...}，插件调用另有可信 execution；失败为 success:false/error，运行时错误可附 error_code/error_stage。guest JSON 位于 data 内，不应自行包一层 success/data。

| action | 参数 | 响应、错误与例子 |
| --- | --- | --- |
| plugin_capabilities | 空对象 | data 含 available、api_version=1、runtime=WAMR、runtime_version=2.4.6、mode=interpreter、isolation、wasi=false、guest_threads=false、execution_timing、host_limits、模块/JSON上限、limits 与 ffmpeg。例：{id:q,action:plugin_capabilities,params:{}}；available=false 表示构建未提供运行时 |
| plugin_set_root | root：宿主选择的已存在私有绝对目录，UTF-8 至多 32768 字节，不能是文件系统根 | data={configured:true}；缺字段、非目录、相对路径等失败。例：{id:r,action:plugin_set_root,params:{root:宿主插件目录}}。这不是给插件选择任意目录的能力 |
| plugin_invoke | module_path、entry、request、limits；entry 仅四业务名，request 必须对象；module 必须处于配置后的受信插件根下 | data 为 guest 响应，execution={queue_us,setup_us,guest_us}；未知导入/导出、模块/JSON/内存错误、陷阱、超时、忙和取消失败。例：{id:i,action:plugin_invoke,params:{module_path:已安装模块,entry:Basic_info,request:{api_version:1},limits:{memory_mb:16,time_ms:1000,fuel:1000000}}} |
| plugin_ffmpeg | 只允许 input、output、arguments、input_type、output_type；均由应用绑定，arguments 来自已校验操作 | 正常媒体任务进度/终态，经现有 worker、暂停与取消路径；非法计划、路径、编码或预算返回失败。例：{id:t,action:plugin_ffmpeg,params:{input:宿主当前输入,output:宿主暂存输出,arguments:[-af,volume=-6dB],input_type:audio,output_type:audio}} |

上表是读者可辨识的对象示意，路径由宿主填充，不是可从插件复制执行的 JSON。原生最多允许 2 个已接纳 plugin_invoke 等待/执行请求；解释器串行调度，队列及准备超时分别报告宿主阶段，不应归因于 guest time_ms。

## 错误与调试

| 错误类 | 典型码/现象 | 处理 |
| --- | --- | --- |
| 安装与兼容 | unsafe_path、invalid_module、invalid_icon、invalid_wallpaper、capability_unavailable、app_incompatible | 修正包布局、资源或真实兼容声明 |
| 元数据/协议 | metadata_mismatch、invalid_response、invalid_host_request、undeclared_node | 清单重新生成并编译，按对应严格对象返回 |
| 启用与生命周期 | feature_disabled、plugin_disabled、node_disabled、dependency_missing/version/cycle、cancelled | 检查当前启用、依赖与节点状态，不复用旧授权快照 |
| 运行时 | runtime_unavailable、runtime_busy、runtime_failure、timeout、host_timeout | 区分后端不可用、宿主排队/准备和 guest 执行；保留 stage |
| guest 与 I/O | guest_error；host_response.ok=false；host_budget | 业务错误明确返回，普通 I/O 失败先看 ok；预算失败不能继续重试当前轮 |

这是诊断类别，不保证每个 FormatException 都有独立稳定错误码。I/O 的 ok=false 只提供消息；外层 PluginException 可附 code/stage。日志记录当前插件身份、阶段及耗时，不要输出凭据。SDK Node 自测验证 ABI/guest，仍需在目标应用验证授权、图连接、原生执行和产物。

## 机器可读契约与源码

- [清单 Schema](/schemas/plugin-manifest.schema.json)、[公共请求](/schemas/plugin-request.schema.json)、[完成响应](/schemas/plugin-node-execute-response.schema.json)。
- [主题](/schemas/theme.schema.json)、[AI](/schemas/ai-config.schema.json)、[语言](/schemas/language.schema.json)、[图标](/schemas/icon-pack.schema.json)、[技能](/schemas/agent-skills.schema.json) Schema。

Schema 与 SDK 源保持镜像，但只描述结构的一部分：公共请求允许 entry 扩展字段，完成响应不描述中间续调，也不替代权限、实时状态、UTF-8 字节预算、滤镜语法或图像解码。

源码依据：[清单及能力](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manifest.dart)、[管理器与续调](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart)、[I/O 宿主](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_permissions.dart)、[媒体能力](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_execution.dart)、[应用操作分派](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart)、[原生 Wasm](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_runtime.cpp)、[原生 FFmpeg 计划](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/plugin_ffmpeg.cpp)、[SDK 头文件](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk/include)。语言、图标、技能及主题/AI 的解析依据另见[内部架构](./architecture.md)。源码链接指向仓库定位，当前未提交扩展可能尚未进入远端。
