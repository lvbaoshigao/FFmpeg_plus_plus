# 逻辑控制图与子链

普通处理图用数据线连接媒体步骤；逻辑控制图再用控制线决定步骤是否启用，或用逻辑块组织一段处理链、重复处理、按文件属性执行。本页从已有的[视频截取图](./first-file.md#从文本写一个最小可用处理例)开始，先加入结果明确的恒 1 门。

## 为处理节点加入使能控制

### 1. 添加一个逻辑门节点

在原图的 `nodes` 数组末尾添加：

```json
{
  "id": "enabled",
  "type": "start",
  "gate": "const1",
  "params": {},
  "x": 100,
  "y": 400
}
```

当前模型用 `type: "start"` 作为逻辑门占位，`gate` 才指定门类型。它不是第二个媒体源，不要给它连接媒体数据线。

### 2. 添加控制线，保留原有数据线

在 `connections` 数组中添加：

```json
{"id": "c3", "from": "enabled", "to": "clip", "kind": "control"}
```

| 路径 | kind | 作用 |
| --- | --- | --- |
| `source → clip → output` | `data` 或省略 | 输入视频经截取后输出 |
| `enabled → clip` | `control` | 恒 1 门使 clip 保持启用 |

结果应为 4 个节点、3 条连线。`kind` 不能省略，否则门会被误写成数据线。GUI 中从逻辑门输出拖到处理节点的使能端，建立的也是控制线。

### 3. 检查并运行

先检查 ID 和引用，再[封装导入](./pack-import.md)。确认原来两条数据线仍在，用一份超过 8 秒的视频测试；预期截取范围仍为第 2～8 秒。完整的[控制与分组 JSON](/examples/controlled-clip.json)包含本门、本控制线和下文分组框。

不要仅把门改为 `const0` 并期待自动输出原片。当前执行器会跳过明确禁用的非末尾步骤；若最后一个实际处理步骤被禁用，会拒绝构建任务，因为没有步骤负责写最终产物。一个 FFmpeg 合并步骤中的多个节点也可能整体受到禁用影响。

## 控制网络的真实含义

控制线可从逻辑门输出，或具有状态端口的普通节点输出，连接到逻辑门输入或普通节点使能端。当前普通节点的状态输出在构建计划时按启用值 `1` 求值，**不表示该节点的实时处理已经成功**。不要据此编写失败重试或等待任务完成的信号网络。插件控制端口还要求当前启用的声明具有 `IsLogic` 能力。

多个控制信号接到同一使能端时按“或”合并：任一为 1 即启用，全部明确为 0 才禁用。没有控制线默认启用；无法确定的门值也按启用处理，不能把悬空输入当成可靠的关闭信号。未知门名虽可作为 V3 文档保留，执行检查会拒绝它。

数据和控制连接的整体图不能存在自环或回路。循环操作不靠把下游连回上游实现，而由 `logicBlocks` 描述。可保存的命名端口字段也不能用来绕过当前单输入执行模型。

## 逻辑门字段与参数

门名大小写敏感，写在节点的 `gate`，其参数仍放 `params`：

| gate | 输入数 | 参数与当前行为 |
| --- | --- | --- |
| `and`、`or`、`nand`、`nor`、`xor`、`xnor` | 最多 2 | 输入来自控制线，参数可为空 |
| `not` | 最多 1 | 单输入取反 |
| `const1`、`const0` | 0 | 固定输出 1 或 0 |
| `timeTrigger` | 0 | `tt_date`、`tt_start`、`tt_end`，按当前本机系统日期/分钟判断 |
| `random` | 0 | `probability` 为 0～100 的数字，缺省 50；按节点 ID 哈希得值 |
| `filenameMatch` | 0 | `text` 和 `pattern` 字符串，忽略大小写做包含比较 |
| `extensionMatch` | 0 | 同样读取配置中的 `text`、`pattern`，做后缀比较 |

`random` 不是每轮重新抽签的随机数；同一节点 ID 和概率会重复得到相同结果。两个文本匹配门**不自动读取当前任务文件名**。要根据实际源文件判断，请使用条件块。

例如，时间门的 `params` 可写为：

```json
{"tt_date": "", "tt_start": "09:00", "tt_end": "18:00"}
```

日期空串表示每天；日期非空时用 `yyyy-MM-dd`。开始时间用 `HH:mm`，结束时间空串表示仅匹配开始分钟；结束早于开始可表达跨午夜区间。它在求值时检查时间，不是一个到点自动启动的任务调度器。

文本门参数例：

```json
{"text": "sample.MP4", "pattern": ".mp4"}
```

对 `extensionMatch`，此例结果为 1，因为给定文本以该模式结尾；配置没有自动引用真实媒体名称。

## 用逻辑块表达一段子链

这里的“子链”是一张图中的一段普通处理链，用原节点 ID、普通数据线及一个逻辑块组织。当前 V3 **没有可执行的嵌套 graph、子图调用节点或 `subgraphs` 字段**。在扩展字段里存入类似对象只能保留数据，执行器不会调用它。

以 clip 这一段为例，在图根添加 `logicBlocks` 数组，放入下列完整块对象：

```json
{
  "id": "group1",
  "type": "group",
  "name": "截取步骤",
  "childNodeIds": ["clip"],
  "params": {},
  "x": 330,
  "y": 110,
  "width": 290,
  "height": 190
}
```

`childNodeIds` 引用已有处理节点。它不包含源、输出、逻辑门或另一个块。画布位置落在框内不等于属于该块，成员关系以 ID 列表为准；重复复制节点时也必须更新成员引用。

`group` 是组织框，可用于整体移动或折叠，不重复执行，不改变数据线关系。GUI 中可选择“分组”等逻辑块工具并框选处理节点，再在属性面板调整。块的完整字段见[逻辑块对象](./schema.md#逻辑块对象)。

## 固定次数与区间循环

要把上述分组改为固定两轮的循环，将 `type` 改为 `loop`，并把 `params` 改为：

```json
{
  "countMode": "fixed",
  "count": 2,
  "mode": "all",
  "accumulate": false,
  "onError": "stop",
  "retries": 0
}
```

同一子链中的处理节点仍按数据线串接。执行器会把同一个块的一段连续处理调用按轮展开，不能用块成员数组重排数据路径。若希望整个子链每轮一起执行，应让成员在数据链上连续，并避免一个 FFmpeg 合并步骤跨越不同块。

| 参数 | 类型 / 值 | 含义 |
| --- | --- | --- |
| `countMode` | `fixed` 或兼容值 `count` | 使用 `count` |
| `count` | 1～10000 的整数 | 轮数；缺省 10，手写建议明确给出 |
| `countMode: "range"` | 与 `from/to/step` 配合 | 按包含首值的区间计算轮数 |
| `from`、`to` | 整数 | 区间首尾，`to` 不小于 `from` 时按步长推进 |
| `step` | 正整数 | 区间步长，缺省 1 |
| `accumulate` | 布尔，缺省 false | true 时本轮首步骤承接上一轮结果 |
| `onError` | `stop` / `continue` | 默认停止；或按实现跳过失败继续 |
| `retries` | 0～10 的整数 | 失败重试次数，缺省 0 |

例如 `{"countMode":"range","from":3,"to":10,"step":2}` 对应序号 3、5、7、9，共 4 轮。固定 2 次、非累积适合初次验证；10000 只是上限，每一轮仍会实际处理媒体。累积截取等操作会改变后续输入时长，应另外核对参数，不能假设每轮素材与首轮相同。

## 选择性循环

`selectiveLoop` 共享循环参数，另外使用 `mode`：

| mode | 当前行为 |
| --- | --- |
| `all` | 执行全部成员，默认值 |
| `manual` | 按 `selections` 的节点 ID 选择；空选择列表当前按全部处理 |
| `random` | 当前暂等同全部执行，未实现随机抽样 |

手动选择的参数片段如下：

```json
{
  "countMode": "fixed",
  "count": 2,
  "mode": "manual",
  "selections": [{"nodeId": "clip"}],
  "accumulate": false
}
```

`selections` 是对象数组，`nodeId` 应是该子链中已有成员。不要写成字符串数组或新建一个独立图。当前最后一个处理步骤不会因手动未选中而被跳过，程序会发出警告，以保证最终产物仍有人写出。

## 按真实源文件属性判断

条件块使用 `type: "condition"`，`params` 例如：

```json
{
  "condField": "extension",
  "condOp": "eq",
  "condValue": "mp4",
  "condElse": "skip"
}
```

条件比较任务的**源输入文件**，不是某一中间临时文件；在构建处理调用时静态求值。

| 参数 | 可用值 |
| --- | --- |
| `condField` | `extension` 扩展名（不带点）、`filename` 文件名、`fileSize` 字节数、`inputPath` 完整路径、`parentDir` 所在目录名 |
| `condOp` | `eq`、`ne`、`contains`、`startsWith`、`endsWith`、`gt`、`lt`、`ge`、`le` |
| `condValue` | 字符串；做数值比较时也用可解析的数字字符串 |
| `condElse` | `skip` 跳过该段继续，或 `stop` 停止任务；默认 skip |

字符串比较忽略大小写，数值比较任一侧无法转为数字时为 false。不支持用该字段直接检查分辨率、时长等需要解码探测的信息。

::: warning 最后处理步骤的例外
条件块中的最后一个实际处理步骤当前不会被条件跳过，甚至 `condElse: "stop"` 对该末步也不生效；执行器会给出警告。若要测试条件，先用至少两个处理步骤，让条件仅包住前一段，后面保留一个始终执行的处理步骤。输出节点本身不算这个后续处理步骤。
:::

## 保存与验证顺序

V3 可以保存尚未完善的控制图、未知块和额外字段，所以保存成功不能证明控制语义正确。完成后依次核对成员唯一性、数据线连通、控制端口、是否有环、条件与循环参数，再用短素材检查计划警告、轮数和最终产物。

Python 教程工具检查已知节点和控制端口能力，但不计算门值、完整块语义或当前插件状态；它也不能理解任意未来扩展。更详细的 GUI 操作与边界见[逻辑门与逻辑块](../nodes/logic.md)。

## 实现依据

- [图模型](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart)：门名、块字段、次数和条件默认值。
- [图执行器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart)：使能求值、条件源文件、选择性循环和末步保护。
- [任务执行与循环展开](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/providers/app_state.dart)、[连接策略](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_connection_policy.dart)。
