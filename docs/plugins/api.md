# 插件清单与 API v1

本页是插件对外字段与 WASM ABI 的统一参考，描述[当前开发工作区](../reference/versions.md)。插件系统在 beta2 标签之后引入；清单里的版本范围不能证明某个已发布版本具备此功能。开发步骤见[开发流程](./development.md)，实现分工见[内部架构](./architecture.md)。

插件包扩展名为 .fppplugin，内容为 ZIP，根目录必须有 manifest.json。WASM 插件通过 module 指定一个相对 .wasm 路径；只提供主题或 AI 目录的数据包可省略 module。禁止绝对路径、目录穿越、符号链接及不受支持的清单字段。SDK 提供对应 JSON Schema；宿主仍执行更严格的语义和资源校验。

## 最小结构

~~~json
{
  "format_version": 1,
  "id": "org.example.audio-tools",
  "api_version": 1,
  "app_version": ">=6.0.0-beta2 <7.0.0",
  "Basic_info": {
    "Name": "Audio Tools",
    "Version": "1.0.0",
    "IsPreview": true,
    "Summary": "Audio tools implemented through the host API.",
    "localizations": {
      "zh-Hans": {"Name": "音频工具", "Summary": "通过宿主 API 实现的音频工具。"}
    }
  },
  "module": "plugin.wasm",
  "Node_info": [],
  "permissions": {"files": {"read": false, "write": false}, "network": []},
  "limits": {"memory_mb": 16, "time_ms": 1000, "fuel": 1000000},
  "dependencies": []
}
~~~

本例展示清单结构；`plugin.wasm` 必须由实现同一元数据的源码编译产生，不能仅凭这份 JSON 导入运行。`format_version`、`id`、`api_version`、`app_version` 和 `Basic_info` 为必需根字段；节点列表非空时还必须提供 `module`。`Node_info`、`permissions`、`limits`、`dependencies`、`themes`、`ai_configs`、`settings`、`required_capabilities` 是支持的其余根字段。Node_info 最多 128 项，依赖最多 32 项，主题与 AI 目录各最多 64 项；不得重复节点或依赖 ID。

`app_version` 使用以空格连接的比较器，例如 `>=6.0.0-beta2 <7.0.0`，它只约束宿主报告的版本号。使用新增扩展时，另按[宿主能力](#宿主能力)声明真实要求。旧清单省略新增可选字段仍可由当前宿主解析；旧宿主的严格未知键校验可能拒绝新字段，ABI 与包格式不因此升版。

Basic_info 必需；字段大小写固定。ID 是小写反向域名，Version 为语义版本。Author 可选（非空显示名，最多 120 字符）；Icon 可选，使用包内相对路径指向 PNG/JPEG/WebP/GIF 图像，必须符合包路径与文件安全限制。安装、启用和调用受 api_version、app_version 与依赖约束控制。`Basic_info.localizations` 可选，为 Name、Summary 提供按 locale 区分的显示文本；原始 Name、Summary 仍必需，作为最终回退值。

## 节点声明及宿主 UI 扩展

~~~json
{
  "id": "audio_gain",
  "name": "Audio Gain",
  "fun": "Adjust audio gain in decibels.",
  "IsLogic": true,
  "IO": {"inputs": 1, "outputs": 1},
  "input_types": ["audio"],
  "output_type": "audio",
  "schema_version": 1,
  "localizations": {
    "zh-Hans": {"name": "音频增益", "fun": "调整音频增益。"}
  },
  "fields": [
    {"key": "decibels", "label": "Gain (dB)", "type": "number", "default": -6, "min": -60, "max": 12, "localizations": {"zh-Hans": {"label": "增益 (dB)"}}}
  ]
}
~~~

- 未在 Node_info 中声明的节点不会注册。v1 数据节点固定一入一出；input_types 是 video/audio/image 的非空去重子集，仅省略时默认三类，null、空数组、重复或非法类型会拒绝。output_type 独立声明一种目标媒体类型，两者可以不同；schema_version 省略为 1，fields 省略为空且最多 64 项。当前只有 ffmpeg.execute 支持跨媒体类型转换；旧 operation 仍要求输入与输出同类型。
- IsLogic 表示是否允许现有使能/状态控制连接，与声明布尔门类型不同。宿主保持既有数据流与控制流的语义。
- fields 支持 number、integer、string、boolean、select；每项有稳定 key、label、type 和 default。数值可带 min/max；select 使用去重字符串 options，默认值必须属于选项。
- **可选多语言显示文本：** `Basic_info.localizations` 仅允许 `Name`、`Summary`；每个 `Node_info` 项的 `localizations` 仅允许 `name`、`fun`；每个 field 的 `localizations` 仅允许 `label`。形状为 {"locale-tag": {"显示字段": "译文"}}。每个 localizations 对象最多 32 个 locale；只翻译显示文本，不要放 ID、field key、参数值、范围、权限或执行逻辑。缺少 localizations 时仍使用原有单语言格式。
- Locale tag 以 2–8 个字母开头，可追加由连字符或下划线分隔的 1–8 位字母数字子标记；长度最多 63。宿主将 `_` 规范为 `-`，语言小写、四字母 script 首字母大写、两字母 region 大写、其余子标记小写。规范化后重复的 locale 和未知显示字段会被拒绝。
- 翻译按字段独立选择：完整 locale → 逐级移除末尾子标记后的父 locale → `en` → 对应必需的原始 `Name`、`Summary`、`name`、`fun` 或 `label` 字符串。非法宿主 locale 按 `en` 处理；部分翻译表合法，其他缺失项各自回退。
- 清单中的 legacy 字符串仍必需，WASM `Basic_info`/`Node_info` 元数据响应仍须与完整声明一致（包括完整 localizations 表）；宿主不会按当前语言改写 guest 元数据。新字段需由理解它的宿主解析，旧版严格校验器可能拒绝；发布前应核实目标宿主构建和能力要求，不能以示例版本范围推断已发布版本支持；不要仅因显示字段变化提高 ABI 版本。
- **UI 是宿主 API。** 插件只返回字段声明和业务数据，Flutter 组件、输入校验、布局及无障碍交互由宿主现有控件实现。不能把任意 Widget、Dart 源码、HTML 或 native UI 注入应用。
- 图中持久化的节点类型固定为 `"type": "plugin"`，插件身份和版本放在 `params._plugin`（`id`、`node`、`version`、`schema_version`、`snapshot`），用户字段放在同级 `params.values`。编辑器/MCP catalog 为创建节点提供 `plugin:<plugin_id>/<node_id>` 描述符；它不是图文件的 `type`，不能写入持久化节点。执行必须根据当前启用的真实声明重新校验；图中快照不能扩大能力、参数范围或权限。

## 新增节点协议字段

`settings` 位于清单根部，形状为 `{"schema_version":1,"fields":[...]}`，最多 64 个字段，复用前述字段声明。宿主按 pluginId 独立存储、默认合并并校验，有效 JSON 不超过 64 KiB；不是节点 params、共享 AppConfig 或插件私有文件。每次业务请求的有效值位于顶层 `settings`，不是 `host.settings`。caller 提供的 settings 会被 manager 丢弃并替换，续调沿用首轮快照。禁用保留设置；升级/回滚保留符合新声明的值，其他值使用新默认值；重置恢复默认，卸载删除。

节点可选字段如下：

| 字段 | 约束与缺省行为 |
| --- | --- |
| `default_color` | 不透明 `#RRGGBB`；省略时跟随宿主。显示顺序为用户 node_color → 已启用真实声明 → 缺失插件显示快照 → 宿主主题 |
| `output_policy` | `required`（默认）或 `optional`；不改变一入一出的声明 |
| `category` | `source`、`transform`（默认）、`analyze`、`output`、`control` 稳定分类，不是本地化名称，也不赋予源/终端或逻辑门行为 |
| `connection_rules` | 可含 upstream/downstream，存在的方向必须含 deny 数组；省略或空对象表示无额外拒绝规则 |

`deny` 每个方向最多 64 个去重 selector。selector 必须恰为 `{"builtin_type":"稳定内置类型"}`、`{"plugin_id":"org.example.base","node_id":"tone"}` 或 `{"category":"control"}` 之一，不能混合形状。builtin_type 使用持久化类型名，例如 `start`、`output`、`mediaCompress`，不用 UI 显示名或插件目录描述符。任一端 deny 即拒绝；规则不能放宽方向、媒体、单输入、控制能力或无环等基本校验。

~~~json
{"upstream":{"deny":[{"category":"control"}]},"downstream":{"deny":[]}}
~~~

## 请求上下文与结果

宿主可注入顶层 `file_context`，不放入 params、图文件或 host 内：`{schema_version:1,phase:"design"|"execute",source:metadata|null,input:metadata|null}`。metadata 不含路径，字段包含 name、extension、media_type、size_bytes、duration_seconds、width、height、video_codec、audio_codec、provenance。provenance 为 source/current；extension 不含前导点。设计时无文件则 source/input 为 null，已知原文件可提供缓存元数据，未实际执行的中间输入仍为 null。未知值为 null；execute 的 size_bytes 来自实际 stat，媒体类型、时长、尺寸和 codec 仅在成功 probe 后填写，extension 是实际文件扩展名的小写值，可能含 Unicode/空格。

仅声明 `output_policy:"optional"` 的节点可返回严格单键 `{"output":{"status":"none","reason":"..."}}`；reason 必须非空白、不含 NUL 且最多 2048 字符。required 节点、错误、取消和缺输入仍失败；空 JSON、缺 operation、运行时无响应、零字节/丢失输出与 FFmpeg 失败也不能变成 none。合法 none 不透传源文件。计划 `outputPath` 不是文件存在证明，none 不 stat/打开旧目标。循环每轮末节点仍发布本次运行的真实产物；某轮 none 停止依赖分支，之前新产物保留，只有整次运行没有终端新产物才整体 none。

## 宿主能力

`required_capabilities` 是清单根部的去重字符串数组（最多 32 项），表示包依赖的宿主扩展。当前支持下表六项；未知或不可用的必需能力在检查、安装或启用时拒绝。它与 `app_version` 一起形成兼容门槛，不能仅用版本号替代。

| 能力 | 对应扩展 |
| --- | --- |
| `settings.v1` | 插件级设置和有效设置快照 |
| `default_color.v1` | 节点默认颜色 |
| `file_context.v1` | 无路径文件元信息 |
| `optional_output.v1` | 显式无产物结果 |
| `connection_rules.v1` | 节点附加连接拒绝规则 |
| `theme_wallpaper.v1` | 包内主题壁纸 |

`host.capabilities` 是宿主覆盖的实际能力列表，不信任调用方或图快照。能力名不自动授予文件、网络或 FFmpeg 访问。执行路径可附带 `host.file_context`/`host.optional_output` 兼容提示，但不能替代能力列表。FFmpeg 能力若广告 `resource_limits`，必须完整包含正整数 `max_wall_time_sec`（最多 600）、`max_output_bytes`（最多 536870912）和 `max_buffered_media_bytes`（最多 268435456）；可降低限制，不能超限。旧 backend 可省略整个对象；null、缺键、额外键、非整数或非法值会撤回 ffmpeg.execute。这些是媒体准入、时间和输出/缓冲阈值，不是全平台绝对 RSS 承诺。

## WASM ABI

目标为 WASM32，无 WASI、guest 线程、Core start section 或自动初始化导出。导入限定为下表两个函数，模块名固定 ffmpegpp：

| 导入 | WASM 类型 | 作用 |
| --- | --- | --- |
| request_read | (i32 pointer, i32 capacity) → i32 | 复制 UTF-8 JSON 请求到 guest 线性内存；返回复制字节数，容量不足或错误返回负值 |
| response_write | (i32 pointer, i32 length) → i32 | 提交一个有界 UTF-8 JSON 响应；成功返回长度，错误返回负值 |

长度为字节数，数据不附加 NUL。SDK 的 fpp_read_json 会留出一个 NUL 位置以便示例解析；调用者必须检查负返回值。一次导出调用只允许一次有效 response_write，宿主即时复制并校验 UTF-8 JSON。响应不能是 WASM 指针、任意字符串或输出路径。请求和响应各不超过 256 KiB；较小的 guest 缓冲区也应明确拒绝过长请求。

C/C++ SDK 还提供两个仅头文件 helper：`include/ffmpegpp_json.h` 的 `fpp_json_doc`/`fpp_json_value` 是对调用方 JSON 缓冲区的有界视图；`fpp_json_parse`、`fpp_json_root`、`fpp_json_object_get`、`fpp_json_lookup`、`fpp_json_array_length`/`fpp_json_array_at` 与 `fpp_json_get_i32`/`i64`/`number`/`bool`/`string` 提供结构化读取。字符串 getter 解码 UTF-8 转义到调用方 buffer（capacity 包含末尾 NUL）；无效 UTF-8 与嵌入 NUL 会拒绝。`fpp_host_capabilities_init` 从 request 的 `host` 对象读取宿主能力，并可用 `fpp_host_supports_operation`、`fpp_host_supports_ffmpeg_option` 与 `fpp_host_supports_ffmpeg_filter` 检查声明项。

`include/ffmpegpp_ffmpeg.h` 提供有界计划 writer：`fpp_ffmpeg_plan_init`、`fpp_ffmpeg_plan_set_capabilities`、`fpp_ffmpeg_plan_add_argument`、`fpp_ffmpeg_plan_add_option`、`fpp_ffmpeg_plan_add_filter`、`fpp_ffmpeg_plan_write`/`end` 与 `fpp_ffmpeg_plan_respond`。该计划只生成 `{operation, arguments}`，不接收输入/输出路径。`add_filter` 是简单视频 `-vf` 的便利封装；音频 `-af` 与 `-filter_complex` 使用 `add_option`。helper 提供缓冲区、参数数目及部分 capability 预检；完整滤镜语法、服务端公布的 UTF-8 参数字节上限和最终安全验证仍由 backend 执行。

业务导出全部为 **void(void)**，并导出 memory。宿主使用全新的实例调用，不保留 guest 内存状态：

| 导出 | 必需条件 | 请求 | 响应 |
| --- | --- | --- | --- |
| Basic_info | 有 WASM module 时必需 | JSON 对象 | 直接返回与清单一致的 Basic_info 对象 |
| Node_info | 声明节点时必需 | JSON 对象 | {nodes:[与清单一致的节点声明]} |
| Node_editor_add | 可选 | 带 node_id | {fields:[字段声明]}；没有此导出时用清单 fields |
| Node_execute | 可执行节点需要 | 见下例 | 安全操作描述或有界宿主请求 |

~~~c
#include "ffmpegpp_plugin.h"
FPP_EXPORT(Basic_info) void Basic_info(void) {
    FPP_RESPOND_LITERAL("{\"Name\":\"My Plugin\",\"Version\":\"1.0.0\",\"IsPreview\":true,\"Summary\":\"Example\"}");
}
~~~

上面的片段只展示 ABI，完整可编译模块由 SDK 的 audio-gain 示例提供。不要额外导出 _start、__wasm_call_ctors、__post_instantiate 或 _initialize。

### 节点执行

~~~json
{
  "api_version": 1,
  "plugin_id": "org.ffmpegpp.examples.audio-gain",
  "node_id": "audio_gain",
  "params": {"decibels": -6},
  "media_type": "audio",
  "input_media_type": "audio",
  "output_media_type": "audio"
}
~~~

`Node_execute` 也可用严格的单键 `{"error":"..."}` 返回面向用户的错误说明：值必须是非空白字符串，最多 2048 字符且不含 NUL；不能与 `operation` 等字段混合。此结果由宿主拒绝执行并显示说明，不会启动媒体处理。

v1 允许下列最终结果：

| operation | 参数 | 宿主行为 |
| --- | --- | --- |
| audio.volume | decibels 为 -60..12 的有限数值（含端点） | 通过现有音频音量流程执行 |
| video.flip | axis 为 horizontal 或 vertical | 通过现有视频翻转流程执行 |
| video.scale | width、height 各为 1..16384 的整数 | 通过现有视频缩放流程执行 |
| media.copy | 无 | 由宿主复制当前媒体（输入、输出同类型） |
| ffmpeg.execute | arguments：FFmpeg 输出选项字符串数组 | 仅在 backend 实际声明支持时开放；按发现的选项/滤镜白名单和参数上限校验，再由宿主绑定输入与输出并提交现有任务队列。仅此 operation 可声明跨媒体类型。 |

宿主再次验证媒体兼容、数值和允许操作，再构造执行任务。WASM 请求中的 `media_type` 保持为输入类型（兼容旧字段）；`input_media_type` 与它一致，`output_media_type` 由宿主依据已安装插件的 live 节点声明确定和校验，不能由图快照或 guest 越权修改。节点始终固定一入一出，只有 `ffmpeg.execute` 可跨类型转换；旧 operation 要求输入、输出同类型。backend 若不支持该操作，宿主不会发布 `ffmpeg.execute` 或 `host.ffmpeg` 能力对象。

`Node_execute` 请求的 `host` 对象由宿主注入，不是清单权限，也不能由插件扩大：它包含 `api_version: 1`、backend 当前开放的 `operations`，以及可选的 `ffmpeg` 能力对象。存在时，`host.ffmpeg` 包含 `api_version: 1`、`max_arguments`、`max_argument_bytes`、`max_total_argument_bytes`，以及 backend 公布的 `options` 和 `filters` 安全允许列表。v1 上限分别为 128 个参数、每项 8192 字节、总计 32768 字节。这些列表是宿主允许的语法范围，不是对当前 FFmpeg 安装所含 codec/filter 的动态探测；宿主可接受的具体处理仍可能因 FFmpeg 构建缺少某 encoder/filter 而失败。插件应按当前列表生成计划；不同 backend 不承诺相同选项。

### 宿主语言与 locale

宿主在所有四个插件 entry 的请求 `host` 中加入 `language`（基础语言子标记）和 `locale`（完整规范化标签）。例如：

~~~json
{
  "host": {
    "api_version": 1,
    "operations": ["audio.volume"],
    "language": "zh",
    "locale": "zh-Hant-TW"
  }
}
~~~

插件可读取 `host.locale` 选择本地化提示或输出文本，必要时用 `host.language` 做语言级判断。locale 接受前述语言/script/region 标签并规范化；缺省或非法 provider locale 使用 `en`。`language` 与 `locale` 只提供当前界面语言信息，不授予文件、网络或其他能力。若请求携带同名值，宿主值覆盖它们，其他 `host` capability 字段保留。每个逻辑调用在首轮捕获 locale，后续 continuation 沿用同一组值；下一次独立调用再读取当时的界面语言。旧版 host 可能不提供这两个字段，guest 应有自己的默认语言。

SDK 在 `ffmpegpp_plugin.h` 中提供 `FPP_HOST_LANGUAGE_PATH`（`host.language`）与 `FPP_HOST_LOCALE_PATH`（`host.locale`），可将它们传给 `fpp_json_lookup` 并用 `fpp_json_get_string` 读取。无需新增 WASM import 或 export；可选公共请求上下文见 SDK 的 `schema/request.schema.json`。

宿主 Dart 元数据模型的解析接口包括 `PluginBasicInfo.displayName(language)`/`displaySummary(language)`、`PluginNodeDefinition.displayName(language)`/`displayDescription(language)`、`PluginFieldDefinition.displayLabel(language)`；`PluginManifest.supportedLanguages` 汇总清单声明的语言标签。

`ffmpeg.execute` 的返回对象必须且只能包含 `operation` 和 `arguments`；operation 固定为 `ffmpeg.execute`，arguments 是受限的 FFmpeg 输出选项字符串数组，不是完整命令行。插件不能指定输入/输出路径、第二个输入、任意命令或 shell 字符串。宿主绑定节点图中的唯一输入/输出，并在现有队列执行；没有任意 shell、任意 FFmpeg 参数或 native DLL/SO 加载能力。

backend 当前公布的输出选项白名单为：`-c:v`、`-c:a`、`-b:v`、`-b:a`、`-crf`、`-q:v`、`-preset`、`-pix_fmt`、`-r`、`-ar`、`-ac`、`-frames:v`、`-t`、`-ss`、`-map`、`-vf`、`-af`、`-filter_complex`、`-f`、`-an`、`-vn`、`-shortest`。值也按选项类型单独校验，包括 codec、preset、pixel format、muxer 的白名单、数值范围和媒体类型限制；重复选项不接受（`-map` 除外）。图片不能使用 `-f` 指定 muxer，并且输出强制为单帧。

滤镜白名单分为：视频 `null`、`scale`、`crop`、`pad`、`hflip`、`vflip`、`transpose`、`rotate`、`format`、`eq`、`hue`、`setsar`、`setdar`、`fps`、`trim`、`setpts`、`split`、`overlay`、`fade`、`unsharp`、`boxblur`、`gblur`、`hqdn3d`、`yadif`、`bwdif`、`reverse`；音频 `anull`、`volume`、`atempo`、`atrim`、`asetpts`、`afade`、`aformat`、`aresample`、`loudnorm`、`dynaudnorm`、`highpass`、`lowpass`、`equalizer`、`bass`、`treble`、`acompressor`、`agate`、`alimiter`、`asplit`、`amix`、`amerge`、`areverse`；音频可视化 `showwavespic` 和 `showspectrumpic`。这些仍只是允许的滤镜名称，不保证某个 FFmpeg 构建实际包含对应实现。 音频可视化滤镜仅能置于 `-filter_complex` 图中使用。

滤镜图采用刻意缩小的语法：最多 64 个滤镜节点；不支持引号、反斜杠转义、空白、`@` 实例名或从文件加载的选项。滤镜选项以受限的冒号分隔字段书写，例如 `scale=iw/2:ih/2`；不支持需要逗号转义的任意表达式。多个链只适用于 `-filter_complex`，并且该选项不能与 `-vf`/`-af` 混用。复杂滤镜链只能从绑定的当前输入媒体标签（如 `0:v`、`0:a`）开始，输出标签必须在当前图中本地定义。`-map` 可引用当前输入流或本地图输出标签（最多 16 项）；不能增加额外输入。`split`/`asplit` 最多输出 16 路。

跨媒体转换时，默认输出后缀按目标类型使用 WAV、MKV、PNG；同类型处理保留原有输出后缀规则，临时文件也使用对应目标类型后缀。最终输出为图像时，视频格式设置不会覆盖图像后缀；自定义输出名的扩展名会归一为图像格式，并在目标文件已存在时选择不冲突的文件名。支持的图片容器会被限制为单帧，实际编码仍受当前 FFmpeg 构建支持的 encoder/filter 影响。

### 可选宿主 I/O

额外能力也经这两个导入传递。当前只有 `Node_execute` 允许宿主 I/O 续调；需要 I/O 时返回严格的 host_request 与 continuation 两键对象：

~~~json
{
  "host_request": {"id": "load-settings", "method": "file.read", "path": "settings.json"},
  "continuation": {"stage": "loaded"}
}
~~~

宿主校验权限、私有目录/精确 origin、配额和剩余时间后，重新实例化并调用同一导出，在原请求上附 continuation 和 host_response：

~~~json
{"host_response":{"id":"load-settings","ok":false,"error":"Permission denied"},"continuation":{"stage":"loaded"}}
~~~

成功结果位于 host_response.result：

| method | 请求额外字段 | result |
| --- | --- | --- |
| file.read | path | {content_base64, bytes} |
| file.write | path、content_base64 | {bytes} |
| http.get | url | {status, content_base64, content_type} |

bytes 是解码后的内容字节数。单次内容上限 128 KiB、整轮累计上限 2 MiB；单插件私有 data 最多 16 MiB、256 个文件。http.get 不跟随重定向，不发送环境凭据；非 2xx 状态仍需由插件检查 status，不能把 HTTP 请求成功等同于业务成功。

权限或路径错误通过 ok=false 返回；超时、预算耗尽和取消直接终止调用，不再向 guest 续调。一次逻辑调用最多 16 个宿主请求，请求 ID 不能重复；所有实例重建与 I/O 共用清单 time_ms 的整轮墙钟预算。每次实例是新的，因此续调状态必须放在有界 JSON continuation 中。权限和包大小细节见 [安全与兼容性](./security.md)。

## 主题与 AI 贡献字段

贡献放在清单的 themes/ai_configs 数组，由独立白名单解析，不接受任意 AppConfig、ThemeData 或 AiProfile 对象。以下示例都是数组中的一个对象，不能单独当作插件清单。开发和用户确认流程见[贡献教程](./contributions.md)。

### 主题预设

放入 manifest.themes 数组：

~~~json
{
  "kind":"ffmpegpp.theme",
  "schema_version":1,
  "id":"demo-glass",
  "name":{"zh":"示例玻璃主题","en":"Demo Glass"},
  "values":{
    "use_theme_color":true,
    "theme_color":"#FF3870B8",
    "theme_color2":null,
    "card_style":"liquid",
    "nav_style":"liquid",
    "pill_style":"liquid",
    "menu_style":"liquid"
  }
}
~~~

name 可使用非空字符串或仅含 zh/en 的语言对象；对象至少含一种语言。values 至多 32 项，只允许下列字段：

| 字段 | 值 |
| --- | --- |
| theme_color、theme_color2 | #AARRGGBB，强调色 AA 必须为 FF；theme_color2 可为 null 以取消渐变 |
| border_color | #AARRGGBB |
| use_theme_color、glass_follow_theme、border_enabled | 布尔值 |
| card_style、nav_style、pill_style、menu_style | theme / liquid / blur / gray |
| glass_effect | liquid / blur / none |
| dropdown_appearance | theme / liquid / frosted / highlight / gray |
| selection_indicator_style | theme / liquid / blur / outline |
| settings_glass_mode | follow / frosted / solid |
| canvas_bg | global / gray / black / white |
| card_opacity、glass_clarity、glass_light_pos、background_opacity | 有限数值 0 到 1 |
| mobile_theme | follow / miuix |
| glass_blur | 0 到 30 |
| glass_highlight | 0 到 1.6 |
| glass_edge | 0 到 2 |
| theme_tone | 0 到 0.8 |
| border_width | 0.5 到 4 |

颜色或数值非法、包含未知键会拒绝导入。主题不修改字体、亮暗模式、动态取色、GPU 兼容或无障碍偏好。宿主把这些 token 应用到已有渲染器，因此 liquid 表示选择现有液态玻璃效果；插件不能直接创建新的 Flutter Theme 或运行任意着色器。

### 壁纸与移动主题

theme envelope 可选 `wallpaper: {"path": "包内相对路径"}`；路径仅允许包内 PNG/JPEG/WebP，不接受绝对路径、目录穿越、GIF 或任意扩展名。存在 wallpaper 时 `values` 可以是空对象；没有 wallpaper 时 values 至少包含一个白名单字段。新增白名单为 `background_opacity`（有限数值 0..1）和 `mobile_theme`（`follow` 或 `miuix`）。

壁纸引用应在 `required_capabilities` 声明 `theme_wallpaper.v1`，以拒绝不支持此扩展的宿主；包内资源必须真实存在并通过解码。插件包单文件 8 MiB 限制先于壁纸处理层 16 MiB 上限，预算的关系及预览副本行为见[安全说明](./security.md#壁纸主题)。只有背景透明度和移动主题 token 时仍使用理解这些字段的宿主；不要由示例 app_version 推断已发布支持。

```json
{
  "kind":"ffmpegpp.theme", "schema_version":1, "id":"demo-wallpaper",
  "name":"Wallpaper demo",
  "wallpaper":{"path":"assets/wallpaper.webp"},
  "values":{"background_opacity":0.82,"mobile_theme":"follow"}
}
```

### AI 目录结构

放入 manifest.ai_configs 数组：

~~~json
{
  "kind":"ffmpegpp.ai-config",
  "schema_version":1,
  "bundle_id":"org.example.models",
  "name":{"zh":"示例目录","en":"Example Catalog"},
  "profiles":[{
    "source_id":"sample-provider",
    "profile":{
      "name":"Example Provider",
      "provider":"openai",
      "api_url":"https://api.example.org/v1",
      "api_path":"/chat/completions",
      "model":"example-chat-model",
      "models":[{
        "id":"example-chat-model",
        "display_name":"Example Chat Model",
        "capabilities":["chat"],
        "input_modalities":["text"],
        "output_modalities":["text"],
        "context_window":8192,
        "max_tokens":2048
      }]
    }
  }]
}
~~~

bundle_id 标识目录来源，source_id 标识该目录中的供应商项，与本机供应商 UUID 不同。供应商支持 openai 或 anthropic 协议，以及白名单字段 name、api_url、api_path、use_responses_api、model、group、context_window、max_tokens、temperature、models。models 必须是数组，条目复用现有模型元数据字段：id、display_name、enabled、capabilities、input_modalities、output_modalities、context_window、max_tokens、temperature、top_p。宿主校验能力/模态枚举、有限数值与上限；每个供应商最多 1024 个模型，单个目录最多 4096 个模型，供应商最多 64 项；source_id 不得重复。api_key、api_keys、custom_headers、proxy_url 和其他非白名单字段不能导入，目录也不能读取本机凭据。

## 权限、预算与依赖声明

`permissions` 省略时文件读写均为 false、network 为空。文件权限形状为 `{"files":{"read":true,"write":false},"network":[]}`，只涉及插件私有 data；网络数组使用精确 HTTPS origin，例如 `https://api.example.org`，不能使用通配符或带路径的 URL。声明后仍须由用户单独授权。调用方法和参数见[可选宿主 I/O](#可选宿主-i-o)，授权行为与路径约束见[安全说明](./security.md)。

`limits` 可含 `memory_mb`（默认 16，1..64）、`time_ms`（默认 1000，1..5000）和 `fuel`（默认 1000000，1..10000000），均为整数。guest 不能通过请求提高这些值；宿主、包、I/O 和媒体预算见[资源预算](./security.md#资源预算与异常隔离)。

`dependencies` 的每项严格为 `{"id":"org.example.base","version":">=1.0.0 <2.0.0"}`。版本比较器以空格连接；拒绝自依赖、重复依赖以及循环，启用时依赖须已安装、启用且兼容，不会自动下载或授权。升级回滚行为见[生命周期说明](./security.md#升级、回滚与持久化)。

## 机器可读契约

- [插件清单 Schema](/schemas/plugin-manifest.schema.json)
- [公共请求上下文 Schema](/schemas/plugin-request.schema.json)
- [Node_execute 完成响应 Schema](/schemas/plugin-node-execute-response.schema.json)
- [主题 Schema](/schemas/theme.schema.json)与 [AI 目录 Schema](/schemas/ai-config.schema.json)

这些文件与 SDK 的 schema 目录逐字节镜像。Schema 用于编辑提示和结构检查：公共请求允许额外的 entry 字段，响应 Schema 不单独执行所有 operation 参数、UTF-8 字节预算或宿主状态校验，也不描述中间 host_request 续调。通过 Schema 不能替代宿主语义与资源校验。
