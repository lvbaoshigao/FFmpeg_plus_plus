# 内置节点完整目录

本页按当前源码 `6.0.0-beta3+2` 的 `PipelineStepType` 枚举列出**全部 55 个枚举值**，并和工具箱可添加项目区分。

- 40 个当前可添加的媒体操作与容器组合：视频 10、音频 14、图片 5、通用 9、容器 2。
- “开始”和“输出”是节点图的两个端点，不计入这 40 个可添加处理项。
- 11 个旧图兼容类型仍能辨认和执行，但不作为新图工具箱选项。
- 插件节点使用一个稳定的 `plugin` 枚举承载，具体插件名/ID 存在节点参数中，插件数量不固定。
- 未知节点使用 `unknown` 载体保留未知类型 ID；未知项不能执行。

列表中的“输入→输出”表示媒体数据类型，不表示处理成功与否。逻辑门通过控制端口传布尔信号，**不是 `PipelineStepType` 枚举项**；全部 13 种门见[逻辑门教程](logic.md)。

## 固定端点（2 个枚举项）

| `PipelineStepType` | 节点名称 | 媒体输入 → 输出 | 使用说明 |
| --- | --- | --- | --- |
| `start` | 开始 | 无 → 当前源视频/音频/图片 | 固定的源对象端点；普通文件编辑使用打开的文件，容器配置使用容器对象。不能用控制门替代源 |
| `output` | 输出 | 视频/音频/图片 → 无 | 固定的最终端点；配置常规输出名称、目录和视频封装。容器组合任务走专门输出路径，见[容器限制](containers.md) |

开始、输出通常随空画布自动创建，也可在控制类别中添加端点。初次插入处理节点时保留已有端点即可；需要多输出方案时，新增端点仍须遵守数据链与执行校验。

## 当前可添加的视频节点（10 个）

| `PipelineStepType` | 工具箱名称 | 数据输入 → 输出 | 关键用途 |
| --- | --- | --- | --- |
| `avProcess` | 音视频处理 | 视频→视频 | 视频编码、画质控制、尺寸/帧率和音轨设置 |
| `subtitle` | 字幕烧录 | 视频→视频 | 外挂或内嵌字幕渲染到画面 |
| `clip` | 片段截取 | 视频→视频 | 按开始/结束时间保留片段 |
| `frame` | 帧提取 | 视频→图片/图片目录 | 单帧图像或范围/全时段采样 |
| `speed` | 变速 | 视频→视频 | 同步改变画面和声音速度 |
| `extractAudio` | 提取音频 | 视频→音频 | 单独提取完整音轨或一段音频 |
| `videoFrameRate` | 帧率转换 | 视频→视频 | 指定目标恒定帧率 |
| `videoDeinterlace` | 视频去隔行 | 视频→视频 | 将隔行素材转为逐行画面 |
| `videoReverse` | 视频倒放 | 视频→视频 | 倒放画面及原音轨 |
| `videoFade` | 视频淡入淡出 | 视频→视频 | 黑场画面淡入/淡出，声音不变 |

完整参数、默认值、实例和执行限制见[视频节点](video.md)。

## 当前可添加的音频节点（14 个）

| `PipelineStepType` | 工具箱名称 | 数据输入 → 输出 | 关键用途 |
| --- | --- | --- | --- |
| `audioQuality` | 音质调整 | 音频→音频 | 码率和采样率 |
| `audioSpeed` | 调整速度 | 音频→音频 | 音频变速且保持音高 |
| `audioVolume` | 调整音量 | 音频→音频 | 固定 dB 增益 |
| `audioCompressor` | 压缩动态范围 | 音频→音频 | 阈值、压缩比、启动/释放和补偿 |
| `audioMetadata` | 元信息编辑 | 音频→音频 | 封面、歌词及其移除选项 |
| `audioFade` | 音频淡入淡出 | 音频→音频 | 首尾音量过渡（淡出起始 0 当前不是自动尾部） |
| `audioNormalize` | 响度标准化 | 音频→音频 | 单遍 EBU R128 `loudnorm` |
| `audioNoiseGate` | 音频噪声门 | 音频→音频 | 衰减阈值下的背景声 |
| `audioDenoise` | 音频降噪 | 音频→音频 | 频域稳定噪声削减 |
| `audioSilenceTrim` | 静音裁剪 | 音频→音频 | 表单表示首尾裁剪；当前结尾停止模式也可能移除内部静音，须先验证 |
| `audioSpectrum` | 音频频谱图 | 音频→单张图片 | 频率/强度静态可视化 |
| `audioWaveform` | 音频波形图 | 音频→单张图片 | 振幅/时间静态可视化 |
| `audioReverse` | 音频倒放 | 音频→音频 | 单独倒放音轨 |
| `audioEqualizer` | 音频均衡器 | 音频→音频 | 低/中/高三个频段增益 |

完整参数与逐项操作示例见[音频节点](audio.md)。

## 当前可添加的图片节点（5 个）

| `PipelineStepType` | 工具箱名称 | 数据输入 → 输出 | 关键用途 |
| --- | --- | --- | --- |
| `imageBrightness` | 亮度调节 | 图片→图片 | 固定或范围亮度 |
| `imageNoise` | 添加噪点 | 图片→图片 | 选择噪点类型与强度 |
| `imageDenoise` | 图片降噪 | 图片→图片 | NLMeans / HQDN3D |
| `imageChannelExtract` | 通道提取 | 图片→图片 | 提取 R/G/B 颜色或灰度强度 |
| `imageCompress` | 图片压缩 | 图片→图片 | 输出格式和有损编码质量 |

细节和练习见[图片与通用节点](image-common.md)。

## 当前可添加的通用节点（9 个）

每项都须选择“媒体类型”，未选择时不能正常连接或执行。详见[支持矩阵及操作](image-common.md#选择正确的媒体类型)。

| `PipelineStepType` | 工具箱名称 | 当前支持类型 |
| --- | --- | --- |
| `mediaCompress` | 体积压缩 | 视频、音频、图片 |
| `metadataStrip` | 元数据删除 | 视频、音频、图片 |
| `mediaConvert` | 格式转换 | 视频、音频、图片 |
| `mediaScale` | 缩放 | 视频、图片 |
| `mediaCrop` | 裁剪 | 视频、图片 |
| `mediaRotate` | 旋转翻转 | 视频、图片（图片表单为角度旋转） |
| `mediaColor` | 色彩调整 | 视频、图片 |
| `mediaSharpen` | 锐化降噪 | 视频、图片（图片表单为锐化） |
| `mediaOverlay` | 叠加 | 视频 |

## 当前可添加的容器组合节点（2 个）

| `PipelineStepType` | 工具箱名称 | 媒体端口能力 | 实际对象与任务边界 |
| --- | --- | --- | --- |
| `concatMedia` | 合并媒体 | 声明视频/音频输入 → 视频输出 | 专门组合容器中的多个视频/音频文件；不接受多条数据线混流 |
| `imageToVideo` | 图片合成视频 | 图片输入 → 视频输出 | 专门把容器图片序列转成一个视频，帧时长为 `1/fps` |

组合直接读取容器清单，当前采用专门任务路径；前后普通节点和输出属性不自动套用。详见[容器组合教程](containers.md)。

## 旧配置兼容类型

这 11 个名称仍在完整枚举和执行分派中，能用于读取旧图，但不在当前新建工具箱目录中。新方案优先改成右侧建议的通用节点。旧图中继承的字段/默认值仍按原表单保存；替换时逐项核对参数，不要只改显示名称。

| `PipelineStepType` | 旧节点显示名称 | 新图建议 | 数据输入 → 输出 |
| --- | --- | --- | --- |
| `imageConvert` | 图片转换 | 格式转换（图片） | 图片→图片 |
| `audioConvert` | 音频转换 | 格式转换（音频） | 音频→音频 |
| `imageCrop` | 图片裁剪 | 裁剪（图片） | 图片→图片 |
| `imageRotate` | 图片旋转 | 旋转翻转（图片） | 图片→图片 |
| `imageScale` | 图片缩放 | 缩放（图片） | 图片→图片 |
| `imageSharpen` | 图片锐化 | 锐化降噪（图片） | 图片→图片 |
| `videoCrop` | 视频裁剪 | 裁剪（视频） | 视频→视频 |
| `videoFilter` | 视频滤镜 | 色彩调整或锐化降噪（视频，按目标选择） | 视频→视频 |
| `videoGeometry` | 画面变换 | 缩放或旋转翻转（视频） | 视频→视频 |
| `videoOverlay` | 画面叠加 | 叠加（视频） | 视频→视频 |
| `imageAdjust` | 图片调整 | 色彩调整（图片） | 图片→图片 |

可执行旧类型仍受当前图校验、参数登记和后端能力限制；未知类型不因位于兼容表中而自动变成已支持节点。

## 特殊枚举载体（2 个）

| `PipelineStepType` | 节点显示 | 数据输入 → 输出 | 行为 |
| --- | --- | --- | --- |
| `plugin` | 插件清单中的动态名称 | 取决于插件声明 | 所有插件节点共用一个枚举值，插件 ID/节点 ID/版本和参数决定具体身份。能否编辑/连接/运行要看已启用插件及其约束 |
| `unknown` | 未知节点 | 无可用媒体输出 | 保留不认识的类型 ID 和原参数供迁移；可以保留或导出文档，但不能用于转码 |

不要把 `plugin` 当成某一个固定效果，也不要因 unknown 可以存档而将它计作执行支持。未知逻辑门和逻辑块另由各自类型载体保留，同样不能执行。

## 计数核对方式

| 分组 | 枚举数 |
| --- | ---: |
| 当前视频、音频、图片、通用、容器可添加处理项 | 40 |
| 固定开始/输出端点 | 2 |
| 旧图兼容项 | 11 |
| `plugin` 与 `unknown` 特殊载体 | 2 |
| **合计** | **55** |

逻辑门是 `gateType` 字段中的另一枚举，13 个内置门；逻辑块是独立的 4 种可创建类型（循环、选择性循环、分组、条件）。它们不在上表 55 个 `PipelineStepType` 中，分别见[逻辑门与块](logic.md)。

## 实现依据

[55 项枚举和端口类型](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart) · [当前工具箱目录](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/node_picker_options.dart) · [通用类型支持表](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/models/models.dart) · [旧类型编辑分派](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/pipeline_editor_page.dart) · [执行器节点计划](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart)

[返回节点编辑器入门](index.md) · [返回完整实例](recipes.md)
