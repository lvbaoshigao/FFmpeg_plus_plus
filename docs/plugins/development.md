# 从最小节点到可分发插件

> 本页保留 Flutter `main` 宿主与共享 SDK 的历史参考。Qt `qt-ui-port` 的安装入口、声明式宿主节点与执行边界以 [Qt 插件系统](./index.md) 和 [Qt 能力与开发](./qt-capabilities.md) 为准。Qt 通用 WASM 队列执行、宿主 I/O 与媒体分析续调尚未接通，不能按下文 Flutter 执行步骤推断可用。

本教程面向已完成[Audio Gain 入门](./getting-started.md)的作者，按当前 **6.0.0-beta3+2** 实现逐步拆开清单、布局、参数、节点贡献、编译和调试。精确限制统一查[完整 API](./api.md)，纯数据扩展另有[贡献教程](./contributions.md)。

## 1. 确定你需要的扩展类型

只分发主题、AI 目录、翻译、图标或 Agent 技能时，使用数据包并省略 module。需要在工作流中根据输入、参数或元信息计算媒体计划时，再写 C/C++ Wasm。节点提供处理计划，媒体字节与输入/输出路径继续由宿主管理。

先写清一个节点接受什么媒体、输出什么媒体、有哪些参数、是否会有合法无产物。v1 节点固定一入一出，分类 source/output/control 不会改变端口语义；不能通过清单创建多媒体输入、任意 Flutter 面板或后台守护服务。

## 2. 创建最小可用节点目录

在 SDK 根目录创建 examples/my-copy，准备下面三个文件。它接收音频，返回 media.copy，不申请私有文件或网络权限。目录结构是：

~~~text
examples/my-copy/
├── manifest.json
├── plugin.c
└── selftest.json
~~~

清单内容：

~~~json
{
  "format_version":1,
  "id":"org.example.my-copy",
  "api_version":1,
  "app_version":">=6.0.0-beta3 <7.0.0",
  "Basic_info":{"Name":"My Copy","Version":"1.0.0","IsPreview":true,"Summary":"Copy the current audio."},
  "module":"plugin.wasm",
  "Node_info":[{
    "id":"copy_audio","name":"Copy Audio","fun":"Copy audio using the host.",
    "IsLogic":false,"IO":{"inputs":1,"outputs":1},
    "input_types":["audio"],"output_type":"audio","schema_version":1,"fields":[]
  }]
}
~~~

plugin.c 使用有界 JSON helper 校验请求，再提交操作：

~~~c
#include "ffmpegpp_plugin.h"
#include "ffmpegpp_json.h"
#include "manifest.generated.h"

static char request_buffer[16384];

FPP_EXPORT(Basic_info) void Basic_info(void) {
    FPP_RESPOND_LITERAL(FPP_BASIC_JSON);
}
FPP_EXPORT(Node_info) void Node_info(void) {
    FPP_RESPOND_LITERAL(FPP_NODES_JSON);
}
FPP_EXPORT(Node_execute) void Node_execute(void) {
    fpp_json_doc doc;
    fpp_json_value root, node, media;
    fpp_i32 length = fpp_read_json(request_buffer, sizeof(request_buffer));
    if (length < 0 ||
        fpp_json_parse(&doc, request_buffer, length) != FPP_JSON_OK ||
        fpp_json_root(&doc, &root) != FPP_JSON_OK ||
        fpp_json_object_get(&root, "node_id", &node) != FPP_JSON_OK ||
        !fpp_json_string_equals(&node, "copy_audio") ||
        fpp_json_object_get(&root, "media_type", &media) != FPP_JSON_OK ||
        !fpp_json_string_equals(&media, "audio")) {
        FPP_RESPOND_LITERAL("{\"error\":\"Expected copy_audio with audio input\"}");
        return;
    }
    FPP_RESPOND_LITERAL("{\"operation\":\"media.copy\"}");
}
~~~

没有 Node_editor_add 时，宿主使用清单字段，因此这个最小模块只需 3 个业务导出。不要手工创建 manifest.generated.h；构建器会生成并加入编译路径。节点身份已由管理器检查，此处 guest 再检查自身业务契约。

添加 selftest.json，让 builder 不只检查元数据，还真实运行节点：

~~~json
{"cases":[
  {"name":"copy-audio","entry":"Node_execute",
   "request":{"node_id":"copy_audio","media_type":"audio","params":{}},
   "response":{"operation":"media.copy"}},
  {"name":"reject-video","entry":"Node_execute",
   "request":{"node_id":"copy_audio","media_type":"video","params":{}},
   "response":{"error":"Expected copy_audio with audio input"}}
]}
~~~

## 3. 编译并导入最小节点

仍在 SDK 根目录：

~~~sh
python3 tools/build_plugin.py --example examples/my-copy --output dist/my-copy.fppplugin --emit-wasm dist/my-copy.wasm --self-test --fixtures dist/my-copy-fixtures.json
~~~

selftest.json 会自动发现，Node.js 是这一步的依赖。成功后导入 dist/my-copy.fppplugin，启用并连接“音频开始 → Copy Audio → 输出”，用短音频运行。宿主复制当前输入；这一步不需要 guest file.read/write。

同 ID 已安装时，修改后需提高 Version 再安装。应用不支持直接覆盖相同或更低版本；升级后重新启用和授权。开发期间可先卸载自有测试包再重装，但卸载会删除该包设置与私有数据。

## 4. 添加参数，决定表单内容

从一个字段开始，在节点 fields 声明，例如：

~~~json
{"key":"decibels","label":"增益 (dB)","type":"number","default":-6,"min":-60,"max":12}
~~~

字段顺序决定宿主表单顺序。可选类型为 number、integer、string、boolean、select；min/max 只用于数值，options 只用于 select。参数不是一段可执行 UI，也没有任意字段依赖表达式或自定义布局 DSL。

然后把 Node_execute 从 media.copy 改为读取 params.decibels，并返回 audio.volume。完整的数值边界与输出实现已经在 Audio Gain 示例中，可以直接从该示例开始修改。不要只往清单添加字段而不实现它：宿主会显示输入框，但不会替你编写业务。

为默认值、上下界、越界、错误类型和错误媒体更新自测。更改 fields 后重新编译，清单与模块元数据才能一致；不要用旧 Wasm 搭配新清单。

## 5. 设计节点外观、分类与连接

在节点声明添加 default_color、category、connection_rules，根部同时声明对应能力：

~~~json
{
  "default_color":"#2F80ED",
  "category":"transform",
  "connection_rules":{"upstream":{"deny":[{"category":"control"}]}}
}
~~~

上面是节点对象片段；把 default_color.v1、connection_rules.v1 放入清单 required_capabilities。颜色只是默认值，用户覆盖优先；连接规则是附加拒绝条件，不能放宽媒体或图结构规则。为每种规则实际尝试允许/拒绝连线，不能只检查清单能解析。

节点表单和视图布局由宿主负责。Node_editor_add 可选，只能回传与清单一致的字段集合，不能临时增加文件选择器、Widget 或放宽参数范围。builder 的 FPP_EDITOR_JSON 只包含第一个节点的 fields，适合单节点示例；多节点可省略该可选入口，由清单渲染，或按 node_id 返回正确字段。Media Toolkit 采用省略入口的方式。

## 6. 将共享选项放入插件设置

单个图节点的参数放 params；所有实例共用的偏好放清单 settings：

~~~json
{
  "settings":{"schema_version":1,"fields":[
    {"key":"quality","label":"质量偏好","type":"select","default":"balanced",
     "options":["fast","balanced","quality"]}
  ]},
  "required_capabilities":["settings.v1"]
}
~~~

这是根部片段，与已有 required_capabilities 合并去重。启用后在插件卡片点“插件设置”，保存 quality；guest 从顶层 settings.quality 读取。它不在 host.settings，也不与 params 混合。一次逻辑调用及续调使用同一设置快照；如果需要立即看到更改，发起下一次独立调用。

加入设置读取分支及无值/非法值用例。仅声明 preferred_quality 而代码从不读取它，不会自动影响编码质量；现有 Media Toolkit 的设置更多用于展示协议声明。

## 7. 添加多语言和输入元信息

显示译文放 localizations，保留原始名称与标签。设置“插件语言”后检查逐字段回退；ID、参数、枚举值和权限不要翻译。Basic_info、Node_info 必须仍返回完整译文表，与清单语义一致。

需要按文件大小、时长或编码判断时，声明 file_context.v1 并读取顶层 file_context。它区分原始 source 和当前 input，没有路径；未知值为 null，设计期输入可能尚不存在。不要把 null 当成零时长。执行、重试、循环应以每次重新提供的元信息为准，不能把设计期缓存写进授权逻辑。

## 8. 返回受限 FFmpeg 计划或可选无产物

需要比四种基础操作更复杂的滤镜时，先读取 host.operations 及 host.ffmpeg，再通过 SDK 计划 helper 构造 ffmpeg.execute。参数只含允许的输出选项，不能加 -i、输出路径、协议 URL 或 shell。跨 audio/video/image 类型也需要此操作。看 Media Toolkit 的 C++ 请求分派和 C 滤镜构造，边界集中在[FFmpeg API](./api.md#ffmpeg-execute-能力对象)。

如果业务有合法“本次无需产物”，先在节点声明 output_policy=optional，根部声明 optional_output.v1，再返回严格对象：

~~~json
{"output":{"status":"none","reason":"当前输入无需生成结果"}}
~~~

它会停止依赖数据支路，不传递旧输入。错误、取消、缺输入、空响应或 FFmpeg 失败必须保持失败。现有 Media Toolkit 虽声明可选输出，业务仍返回计划；不能把其通过自测当作 none 行为已覆盖。

需要私有缓存或 HTTPS GET 时，再声明最小权限并实现[续调状态机](./api.md#可选宿主-i-o)。每次续调是新 Wasm 实例，状态放 continuation；处理 ok=false，避免不断重试直到耗尽同轮预算。

## 先分析当前输入，再生成计划

本节供已有节点需要真实测量的作者使用。完整实现见 SDK 的[响度](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/examples/loudness-normalize/plugin.c)、[静音](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/examples/silence-trim/plugin.c)、[裁切](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/examples/auto-crop/plugin.c)与[共享业务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/examples/common/adaptive_media.h)。这三个独立单节点包使用同一个有界 helper；它们的 output_policy 都是 required，不能以 output.none 掩盖全静音或错误。

1. 在清单声明 media_analysis.v1，app_version 使用 >=6.0.0-beta3 <7.0.0；不申请媒体文件读写权限。只需要元信息决策的节点仍可使用 file_context，不必运行分析。
2. 读取并校验本轮 params 和媒体类型。用 fpp_host_capabilities_init 检查 ffmpeg.execute、最终必需 options/filters；再用 fpp_media_analysis_capabilities_init / supports 检查当前 analyzer 及更小 limits。缺能力直接返回 guest error。
3. 首轮没有 continuation/host_response 时，调用对应 request writer，生成固定 id、stream.index=0 和 stage 的两键信封。writer 返回 FPP_JSON_OK 后才把完整缓冲和长度交给 fpp_response_write；失败不能写部分 JSON。
4. 宿主绑定当前输入，完成受限分析后用原请求快照进入全新 Wasm。不要在 guest 忙等，也不要依赖 static/global 跨轮保存数据。只要 continuation 或 host_response 出现，就必须走续调校验；错 stage/ID/结构不能当作首轮重发。
5. 调用 fpp_media_analysis_response_init 校验 ID/analyzer/stream/状态/有限测量。先看 out.ok，失败返回安全 error，不读取 data。成功 no_result/all_silent 也要按业务处理。
6. 从本轮 data 的数值构建有界十进制滤镜，再用 fpp_ffmpeg_plan 设置本次 host 能力并生成计划。宿主独立复核后执行最终媒体任务，分析本身不产生媒体文件。

首轮响度请求的写法（root 已由本次请求有界解析；所有返回值均检查）：

~~~c
#include "ffmpegpp_media_analysis.h"

fpp_media_analysis_capabilities caps;
fpp_i32 length;
char response[1024];
if (fpp_media_analysis_capabilities_init(&root, &caps) == FPP_JSON_OK &&
    fpp_media_analysis_supports(&caps, "loudness") &&
    fpp_media_analyze_loudness(response, sizeof(response), "analysis-loudness",
        0, -16, -1.5, 7, 0, "after-loudness", &length) == FPP_JSON_OK &&
    length <= caps.max_request_bytes) {
    fpp_response_write(response, length);
}
~~~

这是默认参数的 API 片段；完整示例从已验证 params 读取目标。实际节点还须在 else 返回明确 error，并检查最终 FFmpeg 能力。续调必须使用本轮五测量，不能把手册中的 synthetic 数字复制进业务。

| 节点 | 测量到计划 | 正常边界 |
| --- | --- | --- |
| loudness_normalize | input_i/tp/lra/thresh/target_offset 写入 measured_I/TP/LRA/thresh/offset；目标和 dual_mono 沿用首轮参数；映射0:a:0并设48000Hz | no_result 返回错误，禁止静默回退单遍；linear=true 仍受 FFmpeg 条件限制 |
| silence_trim | trim_start_seconds/trim_end_seconds 写入 atrim，随后 asetpts=PTS-STARTPTS | L=0/R=D 真实复制；内部停顿保持；all_silent 错误，不生成空轨 |
| auto_crop | w/h/x/y 写入 crop；映射0:v:0、0:a:0?，音频copy | 三种no_result均复制；只对实际取样帧保守，不保证未采样瞬间无内容 |

为每个包编写多步 selftest：每步显式写完整原请求、stage 和结构化 host_response，并使用另一组不同测量确认第二轮滤镜随之变化。再加缺能力/analyzer、错stage/ID、ok=false、缺/错测量、参数边界及缓冲超限。silence 增加无静音、只有内部停顿、全静音；crop 增加无黑边、全黑/样本不足；loudness 增加非有限及超安全范围 no_result。SDK 附带套件是 synthetic 业务测试，测试器不会调用 FFmpeg，也不能替代真实媒体/FFI/应用发布检查。

分析有独立且累计的120秒单次/240秒整轮限制，旧guest/I/O time_ms仍累计，最多3次分析并共享16个唯一ID。超时、预算、取消、输入/代次变化不会再次续调；guest 不应自动从首轮重试刷新测量。字段、错误和更小后端限制见[API reference](./api.md#受限媒体分析续调)，构建和实际运行步骤见[SDK how-to](./sdk.md#构建并运行三个分析插件)。

## 9. 调试、打包与交付

1. 保存明确的 selftest.json，真实覆盖每个业务入口和关键分支；--fixtures 保存运行过的请求/响应，不能只改预期而沿用旧模块。
2. 在 SDK 自测通过后，用目标应用检查安装、启用、节点配置、插件设置、拒绝权限、取消和产物。Node 自测不包含原生图校验与媒体执行。
3. 卡片错误先区分安装、metadata、runtime、host I/O 和媒体任务。记录 code/stage；元数据不符时重新生成并编译，不绕过检查。
4. 包内资源由 builder 按清单收集，不执行附带脚本。发布前检查压缩包确实含模块与引用资源，产物写本地 dist，不覆盖应用资产或站点历史下载。
5. 保持插件 ID、节点 ID、参数意义与 schema_version 稳定。v1 没有任意 guest 迁移脚本；破坏性变化应显式处理历史图，不能静默重解释。
6. 提高插件版本，记录实际测试的应用构建、FFmpeg 能力、工具链和命令结果。市场发布附件命名及固定提交资源见[市场说明](./marketplace.md#下载包从哪里来)。

源码依据：[Audio Gain](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk/examples/audio-gain)、[多节点示例](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk/examples/media-toolkit)、[SDK 构建器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/plugin_sdk/tools/build_plugin.py)、[字段与能力模型](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manifest.dart)、[表单与可选编辑入口](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/plugin_step_editor.dart)。
