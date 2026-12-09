# 创建第一张节点图

本页给出两条入门路径。界面练习从配置库创建“音频生成静态波形图”，不依赖某一份素材的时长；文本练习写出“截取视频第 2～8 秒”的完整图。两种图最终都可以导出成当前 **V3 `.fppx`**，区别只在图的创建方式。

## 从界面创建并保存

### 1. 新建一个配置

打开“配置库”，选择节点编辑器配置，再点“新建配置”。输入名称，例如“音频波形图”，点“创建”。当前编辑器会提供“源文件”和“输出”两个节点，并用一条数据线直接相连。

这是模板编辑状态，不需要先选择实际音频；也不会把媒体存入配置。创建配置时已有库条目，后续画布改动需点“保存”才写回条目。

### 2. 在源与输出之间加入波形图节点

1. 删除默认的“源文件 → 输出”连线。桌面端右键连线，选择“删除连线”；移动端长按连线打开同一菜单。
2. 在元素面板找到“音频波形图”，添加到画布。移动端可通过“添加节点”打开工具箱。
3. 从“源文件”的媒体输出端口拖线到“音频波形图”的媒体输入端口，再把波形图的媒体输出端口接到“输出”。
4. 确认画布是 `源文件 → 音频波形图 → 输出`，共 3 个节点、2 条数据线。模板中未指定类型的源节点会按连接的处理节点推断音频类型。

不要把源文件的控制端口接到波形图，也不要保留原来的直连输出线；普通输出节点只接受一条数据输入。端口操作见[连线与端口](../nodes/connections.md)。

### 3. 设置参数和输出名称

选择波形图节点，在属性面板设置：

| 属性 | 本例值 | 作用 |
| --- | --- | --- |
| 宽度 | 1280 px | 输出图片宽度 |
| 高度 | 720 px | 输出图片高度 |
| 图像格式 | PNG | 输出单张静态图片 |

选择“输出”节点，将命名方式设为“添加后缀”，后缀填 `_waveform`；确认输出目录。波形图的处理结果是图片，“保持原格式”不会把它重新变回音频。

### 4. 保存到库，再导出文件

点编辑器“保存”，当前画布写回配置库并返回。重新打开该配置，核对节点、连线与参数还在，再使用“导出配置”。导出对话框可填写介绍；本次先不启用加密，点“导出”后在系统保存窗口选择位置。也可以在配置库条目的导出入口完成同一操作。

当前 GUI 的“新版 FPPX”实际写出 **V3**。将文件另命名为 `audio-waveform-v3.fppx` 便于辨认，但决定格式的是文件头。可对照[真实 V3 波形示例](/examples/audio-waveform-v3.fppx)与[图 JSON 源稿](/examples/audio-waveform.json)核对。导出快照和保存到库是两种操作：只导出后仍应保存，避免退出时放弃了库内改动。草稿用于恢复编辑，不能替代显式保存。

### 5. 用一份音频验证

在项目中添加一份音频，应用刚保存的节点配置，检查输出路径，再手动加入队列。预期结果是一张 `1280 × 720` 的 PNG，不含声音。配置保存和文件导出都不启动媒体任务。应用流程见[配置库](../features/library.md)与[项目与媒体导入](../features/project.md)。

## 从文本写一个最小可用处理例

下面的完整图有 3 个节点、2 条数据线，表示截取视频第 2 秒至第 8 秒。它是便于阅读和版本管理的 **graph JSON**，不是 `.fppx` 文件内容。保存为 UTF-8 文本，也可以下载[视频截取 JSON](/examples/clip-video.json)。

```json
{
  "nodes": [
    {
      "id": "source",
      "type": "start",
      "params": {"file_media_type": "video"},
      "x": 80,
      "y": 160
    },
    {
      "id": "clip",
      "type": "clip",
      "params": {"start_time": 2.0, "end_time": 8.0},
      "x": 380,
      "y": 160
    },
    {
      "id": "output",
      "type": "output",
      "params": {
        "format": "keep",
        "naming_mode": "suffix",
        "naming_value": "_clip",
        "output_dir": ""
      },
      "x": 700,
      "y": 160
    }
  ],
  "connections": [
    {"id": "c1", "from": "source", "to": "clip"},
    {"id": "c2", "from": "clip", "to": "output"}
  ]
}
```

这是能检查并封装导入的最小**处理链练习**。V3 容器还允许保存空图或未连完的图作为草稿，不能用“这个 JSON 能保存”代替执行验收。要运行本例，应准备超过 8 秒、例如 10 秒的视频。

### 每一段如何起作用

`nodes` 定义对象：`id` 是图内引用，不要求是 UUID；`type` 是程序类型名，不能填中文“片段截取”；`params` 放该类型读取的参数；`x/y` 只决定画布位置。

`connections` 定义执行路径。`c1` 从 `source` 指向 `clip`，`c2` 从 `clip` 指向 `output`。省略 `kind` 表示数据线；更改节点数组顺序或移动坐标都不会改变这两条引用。

输出节点把结果文件名加上 `_clip` 后缀。`output_dir` 留空时按应用的输出设置解析；运行前仍要确认最终目录。输入来自项目媒体，`file_media_type: "video"` 是类型声明，不是媒体路径。

### 改成自己的截取范围

将 clip 的 `params` 替换为下列片段，可以表达第 1.5 秒至第 5 秒：

```json
{"start_time": 1.5, "end_time": 5.0}
```

时间用有限 JSON 数字，单位是秒；`end_time` 是结束位置，不是时长。`2` 与 `2.0` 均为数字，`"2.0"` 是字符串。要求 `0 <= start_time < end_time`，并且范围适合实际素材。界面时间输入使用 `时:分:秒.毫秒`，不要把界面显示格式原样写进这些数值字段。

若要改名，把输出参数 `naming_value` 改为 `_short`。不要将这些局部片段单独当作完整图，也不要把图根再包一层 `{"graph": ...}` 后交给教程工具。原生 API 则有自己的 `params.graph` 外壳，见[封装教程](./pack-import.md)。

::: tip 无素材模板和截取预览
当前截取属性编辑器按实际素材时长限制输入。配置库的空模板没有可供预览的视频时长；需要在 GUI 设置截取范围时，先打开一份实际视频的节点编辑器。本页使用波形图演示从配置库零开始的步骤，使用 JSON 演示固定截取参数。
:::

## 把 JSON 变成可导入文件

保留源 JSON，再按[封装、迁移与排障](./pack-import.md)选择：直接调用当前原生后端写 V3，或用教程工具写 legacy 1.2 后在应用中转换。不能仅改扩展名，也不能把本例送进快捷配置 JSON 导入入口。

字幕、叠加图片和插件等外部依赖不包含在 `.fppx` 中。分享配置时另外提供资源，并让接收方核对路径、插件和节点能力。更多结构见[字段参考](./schema.md)，控制图见[逻辑控制与子链](./logic.md)。

## 实现依据

- [配置库](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/config_library_page.dart)：新建 V3 条目、保存回调、导出。
- [节点编辑器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/pipeline_editor_page.dart)：默认源与输出直连、连线菜单、显式保存和导出。
- [波形参数面板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/audio_visualization_step_editor.dart)、[截取参数面板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/clip_step_editor.dart)、[输出参数面板](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/widgets/step_editors/output_step_editor.dart)。
