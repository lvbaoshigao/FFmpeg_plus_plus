# 插件媒体分析续调契约 v1

状态：本轮实现与验收的规范基线。适用分支 plugin-adaptive-analysis，基线提交 f5c85aa0edb50fb52db23f4b970ec4ac4ada5b3f。本文面向插件作者、Flutter 宿主维护者、C++17 后端维护者与独立验收者；描述已批准计划中的新增行为，不表示基线代码已经实现。

第 1–8 节是 **reference**：字段、错误、限制与兼容性必须一致实现。第 9 节是 **explanation**：解释流程与理由。第 10–11 节冻结示例与验收分工。能力名、字段、默认值、错误和上限均已确定，没有待用户选择的产品分支。

依据：[架构](../plugins/architecture.md)、[API](../plugins/api.md)、[安全边界](../plugins/security.md)、[ABI 头](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/include/ffmpegpp_plugin.h)、[请求 Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/request.schema.json)、[响应 Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/node-execute-response.schema.json)。实现定位：[PluginManager.invoke](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart#L600)、[PluginInvocationBudget](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_permissions.dart#L12)、[媒体能力](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_execution.dart#L34)、[BackendClient](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/backend_client.dart#L260)、[AppState](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart#L4860)、[任务 worker](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/server_cpp/src/dll_main.cpp#L330)、[原生媒体校验](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/server_cpp/src/plugin_ffmpeg.cpp#L569)。

## 1. 能力、版本与兼容性（reference）

新增能力名 media_analysis.v1，新增续调 method 为 media.analyze。继续使用 format_version=1、api_version=1、两个 Wasm import、四个业务 export。只有 Node_execute 可以分析续调；Basic_info、Node_info、Node_editor_add 不可以。

现有五个 operation 保持：media.copy、audio.volume、video.flip、video.scale、ffmpeg.execute。现有三个 I/O method 保持：file.read、file.write、http.get；权限、字段、错误信封与预算不变。media.analyze 是第四种受限续调 method，不是第六个 operation，不是新 import，也不是一般 I/O 权限。无需 files.read/write 或 network 授予。

使用本功能的包必须声明 required_capabilities 包含 media_analysis.v1，app_version 使用 >=6.0.0-beta3 <7.0.0；宽版本范围不能替代能力声明。旧包不需要修改。新增能力必须同时满足宿主实现、当前后端有效能力和当前执行的宿主绑定，不能只把名字加入静态 supported 集合。

### 1.1 后端能力对象

plugin_capabilities 成功响应的 data 可增加严格 media_analysis 对象。以下 JSON 只展示完整新增子对象，原 data.available/api_version/ffmpeg 等保持：

~~~json
{"media_analysis":{"api_version":1,"analyzers":["loudness","silence","crop"],"limits":{"max_wall_time_ms":120000,"max_total_wall_time_ms":240000,"max_requests":3,"max_request_bytes":4096,"max_response_bytes":16384,"max_total_response_bytes":49152,"max_media_duration_seconds":14400,"max_crop_samples":12}}}
~~~

| 字段 | 规范 |
| --- | --- |
| api_version | 必需，整数 1；bool、1.5 不合法 |
| analyzers | 必需，1–3 个不重复名称，仅 loudness、silence、crop；顺序无语义 |
| limits | 必需，严格包含示例 8 个键，均为正整数且不大于示例值；max_crop_samples 至少 3 |
| 关系约束 | max_total_wall_time_ms >= max_wall_time_ms；max_total_response_bytes >= max_response_bytes |

后端确认配置的 FFmpeg/FFprobe 可执行、受限分析路由可用后才列出 analyzer。响度探测 loudnorm（含 print_format=json）与音频时间归一化；静音探测 silencedetect；裁切探测 cropdetect 的 skip=0、round=2、reset_count=1 与单帧取样支持。探测总墙钟最多 3 秒、捕获总字节最多 1 MiB；失败保守省略该 analyzer，不能用 ffmpeg.execute 的语法白名单冒充二进制支持。没有 analyzer 时省略整个对象。set_paths、后端重启、工具配置变化使探测缓存失效。

Flutter 仅在 success=true、data.available=true、data.api_version=1、新子对象通过全部校验后接受它。缺失、null、未知字段、未知版本、错误类型、重复 analyzer 或超上限使整个新对象不可用，不影响旧 operation 的独立校验。旧后端没有此对象时保持旧插件可用，不尝试新 action。

### 1.2 guest 可见能力

Node_execute 的 host.media_analysis 与归一化后的后端对象形状相同。host.capabilities 仅在对象有效且本次调用存在可信分析回调和当前输入绑定时包含 media_analysis.v1；对象与能力名必须同时有或同时无。host.operations/host.ffmpeg 独立协商，分析不等于输出变换支持。

管理器从宿主配置和显式内部上下文取得回调、能力、输入身份，覆盖/移除调用方 JSON 的 host.media_analysis 与对应能力名。图快照、guest 响应、原 request 都不能提供绑定。离线解析/安装可以识别新能力并保持禁用；启用、恢复可执行元数据、执行前必须检查后端有效能力，不可用以 capability_unavailable 阻止执行。单个 analyzer 不可用由 guest 预检；仍请求时按第 6 节失败。

元数据与编辑器不得取得可执行分析绑定或可调用的 host.media_analysis。一次 Node_execute 的能力、params、settings、locale 和输入身份固定为首轮快照；配置/代次变化终止旧调用，不能中途换工具继续。

## 2. host_request 严格结构（reference）

外层严格为 host_request、continuation 两键，不得混入 operation、error、output。每次一个请求，无批量/嵌套分析。

~~~json
{"host_request":{"id":"analysis-loudness","method":"media.analyze","analyzer":"loudness","stream":{"type":"audio","index":0},"options":{"target_i":-16,"target_tp":-1.5,"target_lra":7,"dual_mono":false}},"continuation":{"stage":"after-loudness"}}
~~~

| 字段 | 必需性、类型与范围 |
| --- | --- |
| id | 必需，ASCII 字符串，匹配 ^[A-Za-z0-9][A-Za-z0-9_.:-]{0,127}$；与三个 I/O method 共用整轮唯一 ID 集合，失败也消耗 ID |
| method | 必需，固定 media.analyze |
| analyzer | 必需，loudness、silence、crop 三选一 |
| stream | 必需，严格仅 type、index；type 由 analyzer 决定；index 为整数 0..15 |
| options | 必需，严格包含对应 analyzer 的全部字段，见第 3–5 节；宿主不补缺省 |
| continuation | 外层必需，沿用可序列化 JSON 状态；分析续调时紧凑 UTF-8 <=8192 字节、深度 <=16；不能选择输入或后端 action |

新扩展所有对象拒绝未知字段、重复键、NUL、非有限数值、bool 冒充 number、数字字符串、越界和类型不符；null 仅在响应明确允许处合法。JSON 深度 <=16。新 id ASCII 规则只适用于 media.analyze，不收紧旧 method。

音频 duration_seconds 和静音边界均以选定轨首采样为零；宿主在测量链使用 asetpts=PTS-STARTPTS，并以实际解码采样数/采样率核实完整时长。视频采样点从选定轨归一化起点计时；native seek 必须换算该轨 start_time，不能把容器绝对 PTS 当相对秒。

stream.index 是同类型内零起始序号，对应当前输入 0:a:index 或 0:v:index，不是容器绝对 index。音频分析整个选定流的所有声道，不提供声道表达式。视频序号包含 FFmpeg 视频流，选到 attached_pic 时拒绝，不把封面当动态视频。序号不存在或没有相应流均为 analysis_stream_missing。

loudness/silence 接受真实 input_type=audio/video，stream.type=audio。crop 只接受 input_type=video、stream.type=video。拒绝 image、列表、网络、设备、播放清单、多输入。图声明不能伪造 probe 事实。

### 2.1 宿主绑定当前输入

输入是本节点当前输入，可能是上游本轮产物，不保证是原 source。guest 不能取得绝对路径、媒体字节、日志，不能选 source/output/private data。禁止 path、input、output、url、command、arguments、filter、action、timeout、limits 等额外键，藏在 options 也拒绝。

宿主解析受限数字和枚举后自行生成 argv，使用可信工具路径，禁止 shell。原生重新校验字段、本地路径、regular-file 身份、类型和捕获上限。路径沿用 plugin_ffmpeg 的本地单输入限制和 demuxer/protocol 白名单；禁止 URL、百分号序列、遍历、设备、FIFO 和容器跟随外部引用。分析只有内部 null sink，无输出路径。file_context 未知元信息不能绕过原生 probe。

必须有已探测有限正时长 D <=14400 秒（或后端公布的更小值）。未知/空/无可靠时长/超长输入为 analysis_unsupported_input，不截取首段假称整轨测量。实际解码越过 14400 秒也终止，不返回部分结果。音频采样率 8000..384000、声道 1..32；视频有效尺寸每边 2..16384、总像素 <=67108864，超出为 analysis_unsupported_input。硬时限不是绝对 RSS 保证。

## 3. loudness：真实第一遍测量（reference）

| options 字段 | 必需类型与包含端点的范围 | 示例默认 |
| --- | --- | --- |
| target_i | 有限 number，-70..-5，LUFS | -16 |
| target_tp | 有限 number，-9..0，dBTP | -1.5 |
| target_lra | 有限 number，1..50，LU | 7 |
| dual_mono | 严格 bool | false |

使用真实 loudnorm 第一遍，传入以上目标和 dual_mono，从选定音轨开头处理到 EOF，解析 JSON 测量。禁止常量填充、前次输入缓存、抽样、仅返回单遍目标滤镜或从 file_context 推断测量。目标影响 target_offset，不能丢弃它。

所有成功 result 严格只含 api_version、analyzer、stream、status、reason、data。api_version=1，analyzer 与 stream 精确回显请求；id/ok 位于 host_response。

~~~json
{"id":"analysis-loudness","ok":true,"result":{"api_version":1,"analyzer":"loudness","stream":{"type":"audio","index":0},"status":"ok","reason":null,"data":{"duration_seconds":8,"input_i":-23.45,"input_tp":-6.12,"input_lra":4.2,"input_thresh":-33.6,"target_offset":0.03}}}
~~~

| data 字段 | 规范 |
| --- | --- |
| duration_seconds | 有限正 number，完整选定音轨时长，<=14400 |
| input_i | 有限 number，-99..0，映射 measured_I |
| input_tp | 有限 number，-99..99，映射 measured_TP |
| input_lra | 有限 number，0..99，映射 measured_LRA |
| input_thresh | 有限 number，-99..0，映射 measured_thresh |
| target_offset | 有限 number，-99..99，映射 offset |

以下是全静音常见的合法无测量结果：

~~~json
{"id":"analysis-loudness","ok":true,"result":{"api_version":1,"analyzer":"loudness","stream":{"type":"audio","index":0},"status":"no_result","reason":"non_finite_measurement","data":null}}
~~~

FFmpeg 原始有界数字字符串严格解析为 number，不透传原 JSON/日志。缺字段、坏数字为 analysis_invalid_measurement。工具正常结束，但任一必需测量为 inf、-inf、nan（忽略大小写）：status=no_result、reason=non_finite_measurement、data=null。全为有限值但超出表中第二遍安全范围：no_result、reason=measurement_out_of_range、data=null。禁止 clamp 或改为零。

全静音常产生 -inf/inf，使用同一 no_result 规则；不能只凭非有限 loudnorm 值额外断言 all_silent。归一化示例对此返回 guest error，禁止伪造完成或静默回退单遍。

## 4. silence：只裁首尾（reference）

| options 字段 | 必需类型与范围 | 示例默认 |
| --- | --- | --- |
| threshold_db | 有限 number，-80..-20，dBFS | -45 |
| min_silence_seconds | 有限 number，0.05..2 | 0.25 |

使用 silencedetect、mono=false 的所有声道联合静音语义处理完整音轨，单声道安静不能当整轨静音。安静段不足 min_silence_seconds 不形成可裁边界。音频首采样为时间零，解码到 EOF 确定 D；EOF 未闭合尾静音在 D 关闭。不得删除内部停顿，不返回无界区间数组或 silence-removal 命令。

L 为从 0 起的合格静音段结束，否则 0；R 为持续到 D 的合格静音段开始，否则 D。仅可在最多一个音频采样的精度内归一首尾到 0/D，不用毫秒宽容吞掉真实内容。保留当前事件、首尾摘要等常量空间；事件逆序、越界或无法确定边界为 analysis_invalid_measurement。

~~~json
{"id":"analysis-silence","ok":true,"result":{"api_version":1,"analyzer":"silence","stream":{"type":"audio","index":0},"status":"ok","reason":null,"data":{"duration_seconds":7,"leading_silence_seconds":1,"trailing_silence_seconds":1,"trim_start_seconds":1,"trim_end_seconds":6}}}
~~~

| 状态 | data 规范 |
| --- | --- |
| ok | 严格含上述 5 键，均有限 number；0 <= trim_start_seconds=L < trim_end_seconds=R <=D；leading=L、trailing=D-R |
| 无首尾静音 | 仍为 ok，L=0、R=D，两种 silence_seconds=0，不是缺结果 |
| all_silent | 合格静音覆盖整轨，reason=null；data 同 5 键，两个 trim_* 为 null，leading/trailing 均为 D；此状态明确允许首尾统计重叠 |
| 空轨、无法确定 D | 错误，不是 all_silent 或零秒成功 |

~~~json
{"id":"analysis-silence","ok":true,"result":{"api_version":1,"analyzer":"silence","stream":{"type":"audio","index":0},"status":"all_silent","reason":null,"data":{"duration_seconds":4,"leading_silence_seconds":4,"trailing_silence_seconds":4,"trim_start_seconds":null,"trim_end_seconds":null}}}
~~~

all_silent 不生成零时长媒体；示例返回 guest error。三个新示例 output_policy=required，不把全静音、缺流、错误变为 output.none 成功。

## 5. crop：有界黑边采样（reference）

| options 字段 | 必需类型与范围 | 示例默认 |
| --- | --- | --- |
| black_threshold | 有限 number，0..0.25，归一化像素黑阈值 | 0.09411764705882353（24/255） |
| sample_count | 整数 3..12，且不大于 host 限制 | 6 |

只用 cropdetect 黑像素模式，不开放 motion/edge 或滤镜表达式。坐标属于 FFmpeg 默认 autorotate 后进入最终 crop 的帧：90/270 度交换有效宽高；尺寸无法确定或中途变化时拒绝，不能按编码前宽高套用。封面、image、空流不裁切。

固定取样规则：

1. D 为探测时长、N=sample_count，取 t_i=D*(i+0.5)/N，i=0..N-1，覆盖全时长并避开端点。
2. 每点有界 seek 后取第一个不早于该点的帧，最多分析一帧；重复实际 PTS 去重，取不到帧为无效样本。seek 解码受同一次 deadline，禁止改为解码全片。
3. 每样本 cropdetect 使用 skip=0、reset_count=1、round=2；默认 skip=2 不适合单帧。读取原始 x1/x2/y1/y2 内容范围，不能只信向内取整的 crop 字符串。全黑帧负宽高/反向范围是无内容，丢弃；其他损坏/越界输出为 analysis_invalid_measurement。
4. 至少 max(3,ceil(N/2)) 个不同 PTS 的有效内容范围才可裁。取所有内容范围的**包围矩形**，不能取交集或最小矩形。
5. 左/上向下、右/下半开边界向上取最近偶数，向外对齐，不削内容。须 x,y>=0、w,h>=2、四者均偶数、x+w<=width、y+h<=height、面积至少原帧 25%，并确实移除至少 2 像素边界。

~~~json
{"id":"analysis-crop","ok":true,"result":{"api_version":1,"analyzer":"crop","stream":{"type":"video","index":0},"status":"ok","reason":null,"data":{"duration_seconds":4,"width":320,"height":240,"x":32,"y":40,"w":256,"h":160,"samples_requested":6,"samples_valid":6}}}
~~~

ok 时 data 严格含示例 9 键。duration_seconds 有限正 number；其余整数；width/height 为有效尺寸，samples_requested=N，所需最少样本数 <=samples_valid<=N；矩形满足上述限制。

| 正常但无方案 | status / reason / data |
| --- | --- |
| 有效样本不足，包括全黑、极低帧数 | no_result / insufficient_samples / null |
| 包围矩形为全帧，含任何有效全帧内容样本 | no_result / no_black_borders / null |
| 需要削内容对齐、面积太小或几何不能安全应用 | no_result / unsafe_crop / null |

~~~json
{"id":"analysis-crop","ok":true,"result":{"api_version":1,"analyzer":"crop","stream":{"type":"video","index":0},"status":"no_result","reason":"no_black_borders","data":null}}
~~~

判定优先级为：无法解码/坏测量先报错；有效样本不足先 insufficient_samples；样本足够且包围矩形或向外对齐后覆盖全帧为 no_black_borders；其余不安全几何为 unsafe_crop。这样全帧样本不会因奇数尺寸或面积校验变成误裁。

示例对 no_result 返回 media.copy，生成真实副本。解码失败、缺滤镜或恶意字段不是 no_result。只对有效已采样帧保守，不保证未采样瞬间无内容；作者文档明确该局限。

## 6. 响应与错误（reference）

所有 result/data 是封闭结构。ok 状态必须 reason=null 和完整 data；no_result 必须固定 reason 和 data=null；all_silent 只属于 silence。无结果不等于最终 output.none。禁止路径、命令、原 stdout/stderr、任意 metadata、帧数组、采样数据和媒体字节。

普通失败保留现有三键 host_response：id、ok=false、error，**不新增 error_code**。本 method 的 error 固定为下表 ASCII 标记，<=64 字节；guest 可精确比较。后端 FFI 可有 error_code/error_stage，Dart 只映射安全标记给 guest。

~~~json
{"id":"analysis-silence","ok":false,"error":"analysis_stream_missing"}
~~~

| 情形 | 标记与行为 |
| --- | --- |
| 未知字段、类型/范围/流类型组合错误 | invalid_host_request；合法 Node_execute 中有可识别 ID 时允许失败续调 |
| 禁止入口、外层损坏、ID 缺失/非法无法关联 | invalid_host_request，终止整轮 |
| 未协商能力/没有可信绑定 | analysis_unavailable，不调后端，可失败续调；必需能力在启用/执行前缺失先以 capability_unavailable 阻止调用 |
| analyzer 未在有效列表、工具变化后缺滤镜/选项 | analysis_unsupported，可失败续调，并撤回/重探测失效能力 |
| 不接受的媒体类型 | analysis_unsupported_media_type，可失败续调 |
| 输入非安全、存在、可读普通本地文件 | analysis_invalid_input，可失败续调，不含真实路径 |
| 缺指定音/视频流 | analysis_stream_missing，可失败续调 |
| 未知/非正/超长时长、超采样率/声道/尺寸、动态尺寸 | analysis_unsupported_input，可失败续调 |
| 损坏、解码非零退出、工具异常 | analysis_failed，可失败续调，不返回部分测量 |
| 缺字段、坏数字、坏事件或几何 | analysis_invalid_measurement，可失败续调 |
| 正常响度测量非有限/超第二遍范围 | 成功信封 no_result，使用第 3 节 reason；不以 NaN/Infinity/string/null 充数 |
| 单次/累计分析墙钟耗尽 | analysis_timeout，终止整轮、取消原生工作，不再续调 |
| 请求数、重复 ID、请求/状态/响应/捕获字节超限 | host_budget，终止整轮、取消原生工作，不再续调 |
| 后端传输失败或回复错 ID/字段/类型/结构 | host_timeout 或 invalid_response，终止整轮，不传坏数据给 guest |
| 取消、禁用、关闭节点、插件/依赖升级回滚卸载、epoch/generation 变化、功能关闭、dispose | cancelled、node_disabled、stale_invocation 或已有生命周期错误，终止整轮，不再续调 |

~~~json
{"id":"analysis-silence","ok":true,"result":{"api_version":1,"analyzer":"silence","stream":{"type":"audio","index":0},"status":"ok","reason":null,"data":{"duration_seconds":7,"leading_silence_seconds":0,"trailing_silence_seconds":0,"trim_start_seconds":0,"trim_end_seconds":7}}}
~~~

~~~json
{"id":"analysis-audio","ok":false,"error":"analysis_stream_missing"}
~~~

~~~json
{"id":"analysis-crop","ok":false,"error":"analysis_unsupported"}
~~~

可识别 ID 先登记共享 ID/次数，再校验/执行，失败也不能无限重试。任何异常回退先复查活动状态和预算，不能把 terminal 错误吞成普通失败。

## 7. 独立但累计的预算（reference）

| 预算 | 硬上限与计量 |
| --- | --- |
| guest + 三个旧 I/O + 普通续调处理 | 现有 time_ms，默认 1000 ms、上限 5000 ms；累计可信 guest_us 和非 guest 的一般宿主处理/旧 I/O 时间 |
| Wasm 原生排队/准备/传输 | 已有独立 10 秒/5 秒/5 秒保持；无可信 guest timing 的旧后端仍保守计等待墙钟 |
| 所有 host_request | 同一 PluginInvocationBudget 共享 16 次、同一唯一 ID 集合，包括分析和三个旧 I/O |
| 分析次数 | 同轮最多 3 次，受后端更小 max_requests 约束；失败也消耗 |
| 单次分析墙钟 | <=120000 ms，宿主准备派发起，含队列、probe、seek/解码、工具等待、捕获、解析与结果校验；暂停仍计时 |
| 累计分析墙钟 | 同轮 <=240000 ms，所有分析区段墙钟之和，包括失败；无活动分析时不计此项 |
| 实际 deadline | min(后端 max_wall_time_ms，剩余累计毫秒)；不足 1 ms 不派发，guest/清单不能提高 |
| 请求/状态 | 紧凑 UTF-8 host_request <=4096 字节，continuation <=8192 字节；完整 ABI 消息仍 <=256 KiB |
| 回复 | 整个紧凑 host_response <=16384 字节；同轮累计 <=49152，含失败；受后端更小值约束 |
| 旧 I/O 内容 | 单次 128 KiB、累计 2 MiB、data 16 MiB/256 文件不变；分析字节独立记账，无媒体/日志塞入 content |
| 原生捕获 | 同次分析所有子进程 stdout+stderr 累计 <=16 MiB；沿用有界 Subprocess 并在分析层累计；发生截断终止，不接受尾部恰好完整的部分结果 |
| 原生解析状态 | 只留测量、当前事件和 <=12 个样本摘要，持久状态 <=64 KiB；禁止缓存全音轨/全片/无界事件列表 |
| 最终媒体任务 | 已有 600 秒/512 MiB 输出/256 MiB 已知缓冲准入保持；分析不刷新或放大 |

PluginInvocationBudget 只有一个实例。进入可信分析区段时暂停原 guest/I/O 宿主 Stopwatch，另开分析时钟；finally 累加实际墙钟并恢复原 Stopwatch。结果校验计分析区段，其余一般处理计旧预算。新建 Wasm、换 ID、I/O 交错、暂停/恢复、异常、分析内建重试均不重置任何账本。timeout、预算耗尽与代次失效禁止自动从首轮再试；用户明确启动的新独立执行（新 run identity）才可取得新账本。

原生在 FFI 接收/入队时记录单调起点，worker 取得请求后扣除排队耗时；排队已过期不得启动 probe/FFmpeg。原生使用单调 deadline；probe/每个样本共享剩余时限，不能每个子进程重给 120 秒。复用 probeFile 的默认 240 秒但不能收紧时不符合契约。Dart 不可用 budget.wait 的 1–5 秒等待分析，需独立等待且持续检查取消/代次。传输可另留 5000 ms 清理，deadline 后成功数据仍丢弃；传输预留不是可测量时间。

只信宿主/后端的 timing/bytes，不信 guest。包含上限，超出或 deadline 到达即终止；不能因向上取整为秒额外测量一整秒。

## 8. 内部原生桥、任务控制与发布（reference）

新增宿主 action=plugin_analyze，走 plugin_ffmpeg 同一普通媒体 worker，复用父 taskId 的队列/进度/真实暂停/恢复/取消；不能在 Wasm 辅助线程跑媒体进程。BackendClient 提供 pluginAnalyze(taskId, ...) 并用 _runTracked。guest request.id 与父 taskId 不同，guest 不能选择后者。

~~~json
{"id":"host-task-42","action":"plugin_analyze","params":{"input":"/host-bound/current.wav","input_type":"audio","analysis":{"id":"analysis-loudness","method":"media.analyze","analyzer":"loudness","stream":{"type":"audio","index":0},"options":{"target_i":-16,"target_tp":-1.5,"target_lra":7,"dual_mono":false}},"timeout_ms":120000}}
~~~

这是宿主 FFI 形状示例，input 是宿主绑定占位路径，不可放入 guest 消息。params 严格仅 input、input_type、analysis、timeout_ms；analysis 是第 2 节完整请求，timeout_ms 为宿主选择整数 1..120000，后端再限制硬上限；无 output 或 guest argv。

可信回调签名固定为 Future<Map<String,dynamic>> Function(Map<String,dynamic> analysisRequest, Duration timeout)，返回完整原生 reply；回调由 AppState closure 绑定 taskId/input/type/run。Manager 另有 checkActive/checkPaused 等宿主控制，不序列化这些对象。校验和预算处理在 Manager 一侧，BackendClient 仅传受限内部参数。

原生成功：id=父 ID、success=true、data=第 3–5 节 result。失败：success=false、error=安全标记、error_code=同标记、error_stage=media.analysis；无原始路径/日志。Dart 校验回复 ID 及 analyzer/stream 与待处理请求一致后构造 host_response。

| 事件 | 必须行为 |
| --- | --- |
| 正常完成 | 复查 task run、epoch、配置 generation、live 节点/依赖、输入身份、deadline 和结果，再续调新 Wasm |
| 真正暂停 | 冻结同 taskId 的 probe/FFmpeg；不新建请求/重启样本/刷新 deadline；仍查取消/超时 |
| 暂停与回复交错 | 暂停时不开始下个样本、guest、输出任务；可暂存完整有界结果，恢复前复查；原单次时限持续运行 |
| 用户取消/stop-all | 立即锁存，通知原生终止/回收；排队也不执行；晚到成功只清理，不续调 |
| 禁用/节点关闭/升级回滚卸载/依赖失效/功能关闭/dispose | 同步使旧 epoch/generation 失效并撤销相关分析；不能等成功才撤权，普通失败也不能吞失效 |
| 输入变化、重试、循环 | 一轮 canonical path、type、size、mtime 固定，分析前后与应用前查；变化终止。新独立执行重 probe/测量，不借缓存替代 |
| 后端/工具配置变化 | 撤销旧能力快照/调用，新任务重探测 |
| 分析成功后 guest/最终媒体失败 | 分析无媒体产物，不发布预计输出或旧文件 |
| 最终发布 | 新临时目录 staging；完整成功、非空普通文件、输入输出不同、目录/代次复查后原子 rename；最后检查与 rename 无 await |
| 取消/失效晚到输出 | 删除本轮 staging，不替换公开目标、不登记本轮产物；旧目标与已发布的有效循环产物保留，不能冒充本次成功 |

仅实际可冻结工作可显示暂停成功；平台不支持则明确失败/不提供暂停，禁止假暂停。Future.timeout 不是取消进程的证明；异步工作要持有所有权直至线程/子进程回收。

## 9. 流程与理由（explanation）

AppState 取得 live 节点与当前输入，构造无路径 guest 请求，把分析服务作为 Dart 内部回调交给 PluginManager。guest 检查能力与 analyzer，返回分析和 stage。管理器登记 ID/次数、保留首轮快照、进入分析预算，经绑定回调派发 plugin_analyze。

普通 worker 完成安全 probe、完整音频第一遍或视频离散采样，返回有界摘要。管理器复核活动状态、deadline、大小和结构，再用原请求加 continuation/host_response 进入新 Wasm。guest 根据测量返回已有 operation；宿主独立验证并执行，经过 staging 发布。分析时无需保留 Wasm 实例，不能在 guest 忙等。

响度与首尾静音依赖完整轨道，不能套用裁切抽样；超准入/墙钟就明确失败。裁切用有限样本与内容包围矩形保守生成方案，no_result 保留媒体。能力说明当前功能，文件/网络授予仍负责各自权限。

## 10. SDK、三个示例与 fixture（reference）

### 10.1 SDK 交付面

新增 include/ffmpegpp_media_analysis.h，依赖有界 JSON，不加 libc/WASI、动态分配、异常、RTTI 或 ABI。既有 [JSON](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/include/ffmpegpp_json.h) 与 [计划 helper](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/include/ffmpegpp_ffmpeg.h) 旧调用保持源兼容。

以下固定 API 至少交付（返回既有 FPP_JSON_OK 或负错误码；supports 返回 1/0；长度为 UTF-8 字节、不含便利 NUL）：

~~~c
typedef struct fpp_media_analysis_capabilities {
    fpp_i32 api_version;
    fpp_json_value analyzers; /* borrowed, validated string array */
    fpp_i32 max_wall_time_ms, max_total_wall_time_ms;
    fpp_i32 max_requests, max_request_bytes, max_response_bytes;
    fpp_i32 max_total_response_bytes, max_media_duration_seconds;
    fpp_i32 max_crop_samples;
} fpp_media_analysis_capabilities;
typedef struct fpp_media_analysis_response {
    fpp_i32 ok; /* exactly 0 or 1 */
    fpp_json_value host_response; /* borrowed */
    fpp_json_value result, status, reason, data, error; /* borrowed */
} fpp_media_analysis_response;
~~~

request writer 输出完整 host_request + continuation 信封；所有 view 借用调用方请求缓冲区。

函数签名如下：

~~~c
int fpp_media_analysis_capabilities_init(const fpp_json_value *root,
    fpp_media_analysis_capabilities *out);
int fpp_media_analysis_supports(const fpp_media_analysis_capabilities *caps,
    const char *analyzer);
int fpp_media_analyze_loudness(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double target_i, double target_tp, double target_lra,
    int dual_mono, const char *stage, fpp_i32 *out_length);
int fpp_media_analyze_silence(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double threshold_db, double min_silence_seconds,
    const char *stage, fpp_i32 *out_length);
int fpp_media_analyze_crop(char *out, fpp_i32 capacity, const char *id,
    fpp_i32 stream_index, double black_threshold, fpp_i32 sample_count,
    const char *stage, fpp_i32 *out_length);
int fpp_media_analysis_response_init(const fpp_json_value *root,
    const char *expected_id, const char *expected_analyzer,
    fpp_i32 expected_stream_index, fpp_media_analysis_response *out);
~~~

writer 生成完整两键续调信封，continuation 为仅 stage 的对象。stage 为 1..64 字节非空无控制符字符串，dual_mono 仅 int 0/1；先校验参数/容量，失败不 response_write。capabilities 结构保存 analyzer view 与 8 个整数上限；response 保存 ok、status、reason/error view、已验证 data view。view 借用调用方请求缓冲区，不得超过其生命周期。response_init 验 ID/analyzer/stream/状态/有限数值；ok=false 不读 result，不能误当零测量。

新增 schema/media-analysis.schema.json，用 $defs 给 capability、request、hostResponse、各 analyzer 结果；[请求 Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/request.schema.json) 引用 capability/hostResponse；[响应 Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/node-execute-response.schema.json) 增加严格 continuation 分支，保留旧分支；[清单 Schema](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/schema/manifest.schema.json) 接受新能力。三个示例 builder 强制声明该必需能力。

SDK 源、Flutter 扁平资产索引/镜像、公开 Schema 按[同步工具](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/plugin_sdk/tools/sync_assets.py) 更新。新增公开名 plugin-media-analysis.schema.json；公开相对 $ref 按公开文件名重写，不能直接复制失效相对引用。实际应用导出 ZIP 恢复目录后必须可构建/自测三包，源目录构建不代替导出验收。

### 10.2 包、节点、参数、最终行为

三个独立单节点包，旧 Media Toolkit 单遍 audio_normalize 保持含义。

| 目录 / 包 ID / 节点 ID | 声明与 params |
| --- | --- |
| examples/loudness-normalize / org.ffmpegpp.examples.loudness-normalize / loudness_normalize | audio -> audio；number target_i=-16 [-70,-5]、target_tp=-1.5 [-9,0]、target_lra=7 [1,50]；boolean dual_mono=false |
| examples/silence-trim / org.ffmpegpp.examples.silence-trim / silence_trim | audio -> audio；number threshold_db=-45 [-80,-20]、min_silence_seconds=0.25 [0.05,2] |
| examples/auto-crop / org.ffmpegpp.examples.auto-crop / auto_crop | video -> video；number black_threshold=0.09411764705882353 [0,0.25]；integer sample_count=6 [3,12] |

共同声明：Version=1.0.0、IsPreview=true、module=plugin.wasm、IO={inputs:1,outputs:1}、IsLogic=true、schema_version=1、category=transform、output_policy=required、required_capabilities=[media_analysis.v1]、files.read/write=false、network=[]，limits 可用默认 guest 预算。先查 ffmpeg.execute 和最终所需 options/filters，不支持返回明确 guest error。

首轮 loudness 用第 2 节；silence/crop 固定如下，三包 stream.index 均 0：

~~~json
{"host_request":{"id":"analysis-silence","method":"media.analyze","analyzer":"silence","stream":{"type":"audio","index":0},"options":{"threshold_db":-45,"min_silence_seconds":0.25}},"continuation":{"stage":"after-silence"}}
~~~

~~~json
{"host_request":{"id":"analysis-crop","method":"media.analyze","analyzer":"crop","stream":{"type":"video","index":0},"options":{"black_threshold":0.09411764705882353,"sample_count":6}},"continuation":{"stage":"after-crop"}}
~~~

续调验证 stage、ID、ok、analyzer、stream、状态、数值再生成计划。未知 stage/错 ID/坏 result 返回 guest error，不重发首轮；所有 ok=false 也返回 guest error。有界普通十进制格式化，无 locale/逗号/空白，至少保留 6 位小数精度；禁止任意文本拼滤镜。

响度的第 3 节**合成自测**结果生成下列计划。真实执行必须使用本轮五测量，不得用这些常量：

~~~json
{"operation":"ffmpeg.execute","arguments":["-map","0:a:0","-af","loudnorm=I=-16:TP=-1.5:LRA=7:measured_I=-23.45:measured_TP=-6.12:measured_LRA=4.2:measured_thresh=-33.6:offset=0.03:linear=true:dual_mono=false","-ar","48000"]}
~~~

linear=true 请求在可行时线性归一化，不保证 FFmpeg 一定线性；真实 LRA/峰值约束仍权威。no_result 返回 guest error，不回退单遍。

静音第 4 节结果生成下列计划；原输入 3..4 秒内部停顿仍在输出 2..3 秒。L=0/R=D 返回 media.copy；all_silent 返回 error。

~~~json
{"operation":"ffmpeg.execute","arguments":["-map","0:a:0","-af","atrim=start=1:end=6,asetpts=PTS-STARTPTS"]}
~~~

裁切第 5 节结果生成下列计划，仅映射首视频与可选首音轨；no_result 返回 media.copy：

~~~json
{"operation":"ffmpeg.execute","arguments":["-map","0:v:0","-map","0:a:0?","-vf","crop=256:160:32:40","-c:a","copy"]}
~~~

每包至少 manifest.json、plugin.c/cpp、selftest.json、README.md，多源加 build.json。selftest 每步显式给原请求+continuation+host_response，全新实例运行。覆盖成功两步、缺能力/analyzer、错 ID/stage、ok=false、缺/错测量、参数边界、缓冲溢出；响度加 no_result，静音加无静音/仅内部静音/全静音，裁切加无黑边/样本不足。合成测量标 synthetic，不能冒称真实第一遍证据。

### 10.3 真实媒体 fixture 与判定

native-engineer 交付小媒体生成与 server_cpp/tests/plugin_media_analysis_e2e.py，记录生成参数/工具版本，不提交大二进制。使用单声道 48 kHz PCM（专门多声道用例除外）、FFV1/Matroska 无损视频避免编码延迟；独立验收只运行和审查，不修其生产代码。

| fixture | 构成与观测 |
| --- | --- |
| loudness-tone.wav | 8 秒 1 kHz sine、前后各 4 秒的实际样本峰值分别 0.03/0.10（不可把默认峰值 1/8 的 sine 直接乘这两个数后当成实际峰值）；五测量与独立 loudnorm JSON 绝对差 <=0.05；最终 WAV 对 -16 LUFS 偏差 <=0.5 LU、true peak <=-1.3 dBTP，最终计划含本轮五测量 |
| edges-and-pause.wav | 1 秒零+2 秒 sine+1 秒零+2 秒 sine+1 秒零，共 7 秒；L=1/R=6 误差 <=0.02 秒；输出 5 秒误差 <=0.02，2..3 秒内部停顿保留 |
| internal-pause.wav | 2 秒 sine+1 秒零+2 秒 sine，首尾无静音，整段真实副本 |
| silent.wav | 4 秒零；loudness no_result/non_finite_measurement、silence all_silent；示例错误，无公开本轮产物 |
| padded.mkv | 4 秒25 fps，320x240 黑底、白内容 256x160 位于 (32,40)，可带独立音轨；6 不同样本，矩形准确；输出256x160、时长差 <=1帧，音轨内容/时长保留 |
| full-frame.mkv / black.mkv | 4 秒全白/全黑；分别 no_black_borders/insufficient_samples，真实副本不误裁 |
| changing-bounds.mkv | 交替内容矩形，取所有有效样本包围矩形；全帧样本阻止裁切 |
| video-only.mkv | 有视频无音轨，音频分析 stream_missing，crop 正常 |
| multi-track.mkv | 两种幅度音轨与视频；index=1 测第二音轨，缺 index=15 明确错误；attached_pic 不当 crop 视频 |
| damaged.bin / empty.wav | 随机/零字节/截断文件，必须错误，不返回空成功或发布旧文件 |
| rotated/short/VFR | 旋转坐标正确；不同 PTS 去重，样本不足可 no_result；VFR 不越界、不虚增样本 |

E2E 经过真实共享库 FFI init/request/poll/free/shutdown、plugin_capabilities、plugin_set_root、plugin_invoke（新 Wasm 实例）、plugin_analyze、再 plugin_invoke、plugin_ffmpeg，最后验证实际文件。CLI FFmpeg 仅为基准，不替代 FFI 或 AppState 发布验收。

## 11. 实现范围与验收矩阵（reference）

| 任务 / 负责人 | 交付和自验 | 独立验收 |
| --- | --- | --- |
| t2 / native-engineer | C++17 analyzer、实际能力探测、新路由、普通 worker、暂停/取消、严格字段/deadline、原生测试/E2E；不改 Flutter/SDK | t5 真实媒体+FFI；t6 correctness/security 边界审查 |
| t3 / flutter-engineer | 动态能力/旧后端、可信绑定、单 budget 分账、ID/大小/状态、独立等待、取消/代次/输入变化、staging；不把回调暴露为 JSON | t5 Dart 与产物边界；t7 异步间隙/失效审查 |
| t4 / sdk-engineer | helper/Schema/三包、自测、开发 how-to、API/errors/budgets reference、架构 explanation、镜像/公开 Schema/导出 | t5 完整 Schema/导出重建/真实 Wasm；t8 兼容与证据审查 |
| t5 / contract-reviewer | 独立复跑，记命令/exit code/版本/数据/限制/产物，只写验证报告 | 必需项全过才 pass；缺依赖/未跑/skip 不算通过 |
| t6–t8 / contract-reviewer | 分别审查 C++/Flutter/SDK，只读；不修生产实现 | needs_revision/reject 必须 failed+findings；修复需正式再审，邮件不代替 review |
| t9 / sdk-engineer | 仅整合已过验收与审查结果，核最终 diff/镜像/证据 | 不提交/推送/部署/发布，不改原工作区或 third_party |

| 验收组 | 实现者最小验证 | t5 独立内容 |
| --- | --- | --- |
| 能力/ABI | 旧/新后端、缺滤镜、工具变更、静态覆盖、离线安装/启用、禁止入口 | 缺键/null/未知字段/1.5/bool/重复 analyzer/超限；旧元数据/五 operation/三 I/O 回归 |
| 请求边界 | 三 analyzer 全部 min/max/越一点/bool/string/null、path/argv/action/URL/嵌套/重复键与 ID、0/15/16 索引 | Dart/原生分别拒绝，未启工具，无路径/日志/凭据泄露 |
| 测量 | 第 10.3 节、缺流、全静音、无黑边、全黑、内部停顿、非有限/缺字段/坏坐标 | 独立 FFmpeg 基准、真实 FFI、输出响度/时长/尺寸/内部静音、no_result 策略 |
| 时间/次数 | 合法 >1–5 秒分析不耗尽旧预算；guest/I/O仍累计；3/4分析、16/17总请求、重复失败ID、累计耗尽 | 注入时钟/可控进程检查精确边界，不用固定 sleep 制造概率；至少一次真实暂停/超时/取消证据 |
| 数据 | 4096/4097请求、8192/8193状态、16384/16385回复、49152/49153累计、捕获/深度超限 | budget/truncation 后零次续调和输出，不接受截断测量 |
| 生命周期/发布 | pause/resume/cancel、队列/stop-all、禁用、节点关闭、升级回滚卸载、依赖/工具变化、dispose、输入替换 | 可控晚到 fake 逐项确认不续调/派发/rename；真实 staging/旧目标/有效循环产物保留 |
| SDK/导出 | 三包自测、helper C/C++17、公开/SDK离线相对引用、sync --check | jsonschema 实跑且0 skip；PluginSdk.createArchive 真导出ZIP后重建三包自测并走FFI |

以下为交付后标准入口，不表示本文已执行生产测试：

~~~sh
cmake -S server_cpp -B .agents/build/plugin-analysis-native -DFFMPEGPP_BUILD_TESTS=ON -DFFMPEGPP_ENABLE_PLUGINS=ON
cmake --build .agents/build/plugin-analysis-native -j2
ctest --test-dir .agents/build/plugin-analysis-native --output-on-failure
python3 -m unittest discover -s plugin_sdk/tests -v
python3 plugin_sdk/tools/sync_assets.py --check
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/loudness-normalize --output .agents/build/sdk-analysis/loudness-normalize.fppplugin --self-test
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/silence-trim --output .agents/build/sdk-analysis/silence-trim.fppplugin --self-test
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/auto-crop --output .agents/build/sdk-analysis/auto-crop.fppplugin --self-test
~~~

上述从仓库根执行；构建目录由 captain 协调唯一所有者，独立验收用独立目录或已冻结产物，避免并行覆盖。Flutter 从 ffmpegpp_gui 跑窄测试后相邻回归；实现者须交付分析/预算/生命周期/导出确切测试名和命令。原生 E2E 脚本支持 --help，输出可复核 JSON/退出码；t5 记录实际参数，不凭文档推断通过。

不改多输入/输出、连接语义、自定义 UI、WASI、任意 action/命令、媒体字节读取、文件/网络权限模型、外部发布或全平台绝对内存隔离。未实跑的非 Linux 目标明确记限制，不把单机探测当作全平台支持证据。
