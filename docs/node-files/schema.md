# 图文档字段参考

本页描述当前图的 JSON 表示，也是 V3 `document` 模块中 graph 对象的字段含义。V3 文件内使用 CBOR，GUI、原生请求和本地配置库可使用 JSON，两者的字段语义相通，外层封装不同。完整容器见[格式参考](./formats.md)。

## 图根与 API 外壳

保存为源 JSON 时，根对象直接包含图字段：

```json
{"nodes": [], "connections": [], "logicBlocks": []}
```

| 字段 | 类型 | 缺省与用途 |
| --- | --- | --- |
| `nodes` | 节点对象数组 | 可省略，按空数组；定义图中节点 |
| `connections` | 连线对象数组 | 可省略，按空数组；按 ID 引用节点 |
| `logicBlocks` | 逻辑块对象数组 | 可省略，按空数组；定义分组、循环、条件 |
| 其他根字段 | 支持的值 | V3 与 GUI 模型按扩展字段保留，不自动赋予执行含义 |

以上是**文档结构允许范围**。写可运行配置时建议显式给出 `nodes` 和 `connections`，并包含有效源、处理、输出路径。[教程 Schema](/schemas/pipeline-graph.schema.json)与 Python 工具采用更严格的已知类型/完整处理图子集，会拒绝空图等合法 V3 草稿；它们不是完整的文件规范。

原生导出请求将图放在 `params.graph`，例如 `{"action":"fppx2_export","params":{"format_version":3,"graph":{...}}}`。这里 `graph` 是 API 参数名，**不是图 JSON 内还要增加一层 `graph`**。配置库条目的 `name`、`format`、`updated_at` 和外层 `graph` 也不是节点图字段。

### 各种 version 不要混用

| 值 | 所属层 | 当前解释 |
| --- | --- | --- |
| `6.0.0-beta3+2` | 应用版本 | 安装包/工作区版本声明 |
| `format_version: 3` | 导出 API / 读取结果 | 选择或报告 FPPX V3 容器 |
| 文件头 `00 03` | V3 容器 | 读取器识别的显式容器版本 |
| `document_schema_version: 1` | V3 manifest | 容器声明的完整图/快速参数结构能力 |
| 图根 `schemaVersion` | 图扩展元数据 | 当前模型原样保留，没有用它选择读取器或激活功能 |
| 插件 `_plugin.schema_version: 1` | 插件节点身份 | 插件节点声明的兼容版本 |

根字段 `documentId` 可作为文档身份保留，配置库编辑器会使用它；复制文档时已知元素 ID 和该身份可能重新生成。手写最小图不需要增加 `documentId` 或 `schemaVersion`。把 `schemaVersion` 改为 3，既不会生成 V3，也不会使子图、多输入端口等能力出现。

## 节点对象

| 字段 | 类型 | 约束与默认值 |
| --- | --- | --- |
| `id` | 字符串，必填 | 非空，同一 `nodes` 列表内唯一；不要求 UUID |
| `type` | 字符串，必填 | 非空，内置名称大小写敏感；未知名可保留，不能执行 |
| `params` | 对象 | 缺省 `{}`；具体键由节点类型定义 |
| `x`、`y` | 有限数字 | 缺省 `0`；画布坐标，不决定执行先后 |
| `gate` | 字符串 | 可省略；逻辑门名，普通媒体节点省略 |
| `gateType` | 字符串 | 历史读入别名；当前模型写出用 `gate` |
| `type_id` | 整数或精确字符串 | 可省略；保留未知/历史类型身份，不是注册新节点 |
| 其他字段 | 支持的值 | 作为扩展字段保留 |

存在的已知字段必须符合类型，不能用 `null` 代替缺省；例如 `params: null`、`x: null`、`gate: null` 都不合法。较大的类型 ID 应使用精确字符串，不经过浮点数，以免损失 128 位身份值。

```json
{
  "id": "clip",
  "type": "clip",
  "params": {"start_time": 2.0, "end_time": 8.0},
  "x": 380,
  "y": 160
}
```

节点的 `enabled`、`width`、`height` 等额外键可以作为文档字段保留，但当前模型不会因为保存了这些键就把它们解释成统一的禁用开关或尺寸控制。启用控制请使用[控制线](./logic.md)。

### 内置 type 名称

| 用途 | 持久化名称 |
| --- | --- |
| 源与输出 | `start`、`output` |
| 视频主流程 | `avProcess`、`subtitle`、`clip`、`frame`、`speed` |
| 视频其他处理 | `videoCrop`、`videoFilter`、`videoGeometry`、`videoOverlay`、`videoFrameRate`、`videoDeinterlace`、`videoReverse`、`videoFade` |
| 音频 | `audioConvert`、`audioQuality`、`audioSpeed`、`audioVolume`、`audioCompressor`、`audioMetadata`、`extractAudio`、`audioFade`、`audioNormalize`、`audioNoiseGate`、`audioDenoise`、`audioSilenceTrim`、`audioSpectrum`、`audioWaveform`、`audioReverse`、`audioEqualizer` |
| 图片与组合 | `imageConvert`、`imageCrop`、`imageRotate`、`imageScale`、`imageBrightness`、`imageNoise`、`imageSharpen`、`imageDenoise`、`imageChannelExtract`、`imageAdjust`、`imageCompress`、`concatMedia`、`imageToVideo` |
| 通用媒体 | `mediaConvert`、`mediaCompress`、`mediaScale`、`mediaCrop`、`mediaRotate`、`mediaColor`、`mediaSharpen`、`mediaOverlay`、`metadataStrip` |
| 插件承载 | `plugin` |

这是模型的可识别名称表；保留的历史名称不表示元素选择器还提供它。参数用法分别见[视频](../nodes/video.md)、[音频](../nodes/audio.md)、[图片与通用节点](../nodes/image-common.md)、[容器与组合](../nodes/containers.md)。不要把界面中文名写入 `type`。

## 连线对象

```json
{"id": "c1", "from": "source", "to": "clip", "kind": "data"}
```

| 字段 | 类型 | 结构与执行解释 |
| --- | --- | --- |
| `id` | 非空字符串，必填 | 同一 `connections` 列表内唯一；V3 保留原 ID |
| `from`、`to` | 非空字符串，必填 | 必须指向 `nodes` 中已有 ID |
| `kind` | 非空字符串 | 缺省 `data`；执行仅认识 `data`、`control` |
| `fromPort`、`toPort` | 字符串 | 可保存，含空串；**只要出现命名端口元数据，当前执行器即拒绝执行** |
| `order` | 非负整数 | 可保存，不通过该值建立额外输入或重排媒体链 |
| 其他字段 | 支持的值 | V3 保留 |

文档层可以保留未知非空 `kind`，执行层会拒绝。不要用 `fromPort: ""` 作为“默认端口”写法；可运行例中直接省略 `fromPort/toPort`。命名端口字段的存在也不赋予 V3 多路合流能力。

普通非源节点只能有一条数据输入；源可分出独立路径到不同输出，但不能把菱形分支重新接到同一个普通节点。媒体组合请用受支持的容器和组合流程。数据和控制网络都不应回接成环；重复由逻辑块描述。

## 逻辑块对象

| 字段 | 类型 | 缺省与约束 |
| --- | --- | --- |
| `id` | 非空字符串，必填 | 同一 `logicBlocks` 列表内唯一 |
| `type` | 非空字符串，必填 | 已知值为 `group`、`loop`、`selectiveLoop`、`condition`；未知可保存，不可执行 |
| `name` | 字符串 | 缺省空串 |
| `childNodeIds` | 节点 ID 数组 | 缺省空数组；存在的成员须引用已有节点 |
| `params` | 对象 | 缺省 `{}`；根据逻辑块类型解释 |
| `x`、`y` | 有限数字 | 缺省 `0` |
| `width`、`height` | 有限数字 | GUI 模型缺省 `200`、`100`；手写时使用正数 |
| 其他字段 | 支持的值 | V3 保留 |

结构校验只检查引用和字段；执行还要求一个处理节点最多属于一个块，块中不能包含源、输出或逻辑门。`childNodeIds` 是节点引用，不是嵌套图或其他块的引用；坐标落在框内也不自动产生成员关系。参数表与完整步骤见[逻辑控制图与子链](./logic.md)。

## 常用 params

参数有类型和适用节点。程序不会读取自行翻译出来的键，例如 `"结束时间"`；V3 保存该键不表示它产生效果。本页提供可用于示例的参数参考，其他节点请先在属性面板配置，再通过原生导入读取其图。

### 源文件 start

```json
{"file_media_type": "video"}
```

`file_media_type` 为 `video`、`audio`、`image`。它声明输入素材类型，不是路径，也不是最终输出类型。配置库模板中可暂未选择类型，建立媒体连接时再推断；手写可运行图建议明确填写。

### 片段截取 clip

| 键 | 类型 / 示例 | 含义 |
| --- | --- | --- |
| `start_time` | 数字 `2.0` | 开始位置，秒 |
| `end_time` | 数字 `8.0` | 结束位置，秒，不是持续时间 |

要求 `0 <= start_time < end_time`，并匹配真实素材。文本 `"00:00:02.000"` 是界面时间格式，不是此字段所需的数字。

### 音频波形图 / 频谱图

```json
{"width": 1280, "height": 720, "output_format": "png"}
```

宽高用整数像素，界面范围 64～4096，默认 1280×720；格式为 `png`、`jpg` 或 `webp`，默认 `png`。输出单张静态图片，不含音轨。

### 通用媒体节点与体积压缩

通用节点在 `params` 中使用 `media_type: "video"`、`"audio"` 或 `"image"` 指定媒体类型，并填写该操作自己的参数；支持范围仍取决于节点。只填媒体类型不等于完成缩放、转换等操作。

体积压缩 `mediaCompress` 的例子为：

```json
{"media_type": "video", "level": "balanced"}
```

`level` 可为 `light`、`balanced`、`strong`，缺省 `balanced`。它保留到达该节点时的格式，具体限制见[体积压缩](../nodes/image-common.md#体积压缩)。这些是当前工作区能力，旧封装不能使旧应用自动理解此节点。

### 输出 output

| 键 | 类型 / 例值 | 含义 |
| --- | --- | --- |
| `format` | 字符串 `"keep"` | 跟随处理路径的格式；具体输出容器由实际路径支持情况决定 |
| `naming_mode` | 字符串 `"suffix"` | `keep` 保持原名、`suffix` 加后缀、`custom` 自定义名称 |
| `naming_value` | 字符串 `"_clip"` | 后缀或自定义名 |
| `output_dir` | 字符串 `""` | 留空按应用输出规则解析；填写则为本机目录 |

`keep` 不代表“不处理”或强制沿用源扩展名；上游把音频变成图片时，最终输出仍服从图片处理的语义。共享配置前清理不适合接收者的本机绝对路径。

### 插件节点 plugin

持久化 `type` 固定为 `plugin`。`params` 内有 `_plugin` 身份对象和 `values` 用户参数；`_plugin` 包含 `id`、`node`、`version`、`schema_version`、`snapshot`。`plugin:<plugin_id>/<node_id>` 只是元素目录的描述符，不能写入图的 `type`。

参考[插件与压缩组合 JSON](/examples/plugin-media-compress.json)和[插件 API](../plugins/api.md)。snapshot 用于显示和保留配置，执行以当前已安装、启用且兼容的插件声明为准；文件不能用快照授权插件或突破其连接规则。

## 值域、扩展字段与验证顺序

V3 支持 null、布尔、int64 范围整数、有限浮点、UTF-8 字符串、数组和字符串键对象。已知结构字段如 `params`、`x/y` 仍必须符合各自约束，参数内部或额外字段的 null 才能按普通值保留。二进制字节串、NaN、无穷和重复对象键不支持。

手写时依次检查：JSON 能解析 → 已知字段类型 → ID 和引用 → 数据/控制端口与环路 → 节点参数与插件 → 短素材真实输出。V3 文档保存只覆盖前面的结构和预算；教程 Schema/脚本也不能代替最后几项。

原生后端直接导出、导入 V3 可比较完整 graph 的语义。GUI 则会对已知字段应用默认值和标准写法，并保留额外字段。工具应保留源 JSON 与原 `.fppx`；未知容器扩展返回只读时，不应从诊断元数据重建文件。

## 实现依据

- [图模型与 JSON 读写](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart)：根、节点、边、逻辑块的字段和扩展保留。
- [V3 文档结构检查](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx_validate.cpp)、[V3 CBOR 值域](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/fppx3_cbor.cpp)。
- [执行校验](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart)、[端口策略](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_connection_policy.dart)。
