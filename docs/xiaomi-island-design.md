# 小米超级岛分场景设计

以小米官方模板5为基础轻量定制：让用户先看清处理对象，再读百分比、处理状态与可信的剩余时间。保留原生模板结构，按真实任务状态区分文案与强调色。

![六场景概念预览：处理、队列当前任务、暂停、进度未知、完成与失败](/images/xiaomi-island-preview.png)

[查看 SVG 矢量图](/images/xiaomi-island-preview.svg) · [查看 PNG](/images/xiaomi-island-preview.png)

**图为可审阅概念图（NOT device screenshot），未进行 HyperOS 真机验证。** 文件名、百分比、ETA、速度和队列数量均为示例；生产只填实际任务数据。1440 × 1280 是审阅画布尺寸，不代表设备像素或 dp。

## 信息层级与模板选择

- **模板5，有确定进度：** 上方副文本放文件名与真实步骤；下方强调色百分比为主值，白色“处理中／已暂停／正在收尾”为状态，次要色 ETA、速度或等待数量为补充。右侧使用已注册的白色播放标志，底部为同色、无渐变的细进度条。
- **模板2，无确定进度：** 以主标题在上、文件或说明在下的图文结构展示未知进度、排队等待和结果；不传进度组件，不伪造 0%、100% 或空进度条。
- **补充信息可信才显示：** ETA 与速度来自任务采样；多步骤任务的 ETA 明确为本步骤剩余时间。缺失或无效数据省略，暂停后移除过期速度和 ETA。进度与状态文字都保留，颜色只作辅助。

原生模板会按空间裁剪文本，因此文案保持简短。文件名、错误详情与完整队列在应用中查看，卡片不承担完整日志。

## 七个真实场景

| scene | 模板与主信息 | 进度条 | 行为与颜色 |
| --- | --- | --- | --- |
| `processing` | 已知进度用模板5：可信百分比 + 处理中；未知用模板2 | 仅已知进度 | 蓝色；可带实测 ETA、速度、真实步骤与等待数量 |
| `queued` | 模板2：等待处理 + 已知等待数量 | 无 | 黄色；任务尚未开始，不借用上一个任务的百分比 |
| `paused` | 已知进度用模板5：保留百分比 + 已暂停；未知用模板2 | 仅最后可信进度 | 黄色；保留进度，移除过期 ETA 与速度 |
| `finalizing` | 确认所有步骤完成后，模板5：100% + 正在收尾 | 仅真实完成值 | 蓝色；100% 表示步骤处理完成，尚不宣称输出成功，不推算剩余时间 |
| `completed` | 先销进度卡；按已有通知配置展示模板2结果 | 无 | 绿色；已完成，点击返回 FFmpeg++ |
| `failed` | 先销进度卡；按已有通知配置展示模板2结果 | 无 | 红色；处理失败，点击返回 FFmpeg++，不伪装成 100% |
| `cancelled` | 销进度卡；保留既有取消反馈方式 | 无 | 灰色；已取消，不额外增加完成通知 |

准备／进度未知都可落在 `processing + indeterminate`，并非第八个 scene。未知百分比可能发生在准备时，也可能发生在已经处理但没有输入总时长时；现有模型没有可靠的准备阶段字段，因此图中用“处理中”，不声称检测出“准备中”。只有获得可算的真实百分比后才转模板5。

图中“队列当前任务 42% + 另 2 项”仍是蓝色 `processing`：42% 只属于当前任务，另 2 项是等待数量，不是队列总进度。

所有终态都销进度卡。完成／失败是否发通知沿用现有设置；启用时，当前实现另请求约 12 秒的结果岛摘要，属于独立结果反馈，实际展示与时长仍由系统决定。小米焦点通知权限或设备支持不足时使用普通通知兜底；普通通知仍受 Android 通知授权与渠道设置约束；仅 `processing` 且未知进度时可用不定进度动画，`paused`／`queued` 无确定进度时既不画进度，也不播放进度动画，避免暗示正在运行。结果通知点击仅返回 FFmpeg++，不承诺直接打开输出文件或具体任务。

## 与官方字段对应

| 用途 | 官方字段 |
| --- | --- |
| 模板5文本组件1 | `param_v2.baseInfo.type = 1` |
| 上方文件／步骤副文本 | `baseInfo.content`，可选 `subContent` |
| 下方百分比与明确状态 | `baseInfo.title` + `subTitle` |
| 真实 ETA、速度、等待数量等补充 | `baseInfo.extraTitle` |
| 主值强调色 | `colorTitle` / `colorTitleDark`；整段百分比着色，不假设局部富文本语法 |
| 模板2文本组件2 | `param_v2.baseInfo.type = 2`，不传进度组件；也支持主标题颜色字段 |
| 右侧识别图形组件1 | 根级 `param_v2.picInfo`，`type = 1`，`pic` / `picDark` 引用已注册的白色播放标志 |
| 进度组件2 | 根级 `param_v2.progressInfo`，传真实 `progress`；`colorProgress` 与 `colorProgressEnd` 使用同一场景色 |

以上字段依据官方模板库核实，不能据此承诺任意组合组件或自由排版。

## 配色与可读性证据

概念图卡面 `#303030`，通用主文字白色，副文字 `#B8BEC8`；百分比或结果主标题按 scene 使用强调色。主标题的 `colorTitleDark` 用深色场景亮色，`colorTitle` 用浅色通知深色值。下表按 sRGB 相对亮度、`(L亮 + 0.05) / (L暗 + 0.05)` 计算；深色基准 `#303030`，浅色基准白色。

| 角色 | 深色值 | 对深灰 | 浅色值 | 对白色 |
| --- | --- | --- | --- | --- |
| 通用主文字／状态文字／播放标志 | `#FFFFFF` | 13.20:1 | 系统模板控制 | 未测 |
| 副文字与补充 | `#B8BEC8` | 7.06:1 | 系统模板控制 | 未测 |
| processing / finalizing | `#6EA8FF` | 5.47:1 | `#1D5FBF` | 6.10:1 |
| queued / paused | `#FFD078` | 9.14:1 | `#855600` | 6.31:1 |
| completed | `#69D7A0` | 7.43:1 | `#16704A` | 6.09:1 |
| failed | `#FF8A8F` | 5.83:1 | `#B52636` | 6.37:1 |
| cancelled | `#B8C0CC` | 7.20:1 | `#526173` | 6.33:1 |

已测文字色对均超过 4.5:1 的普通文字检查基线；不是跨所有 ROM 的实测结果。进度已达部分使用场景色，但展开进度只提供单套 `colorProgress` / `colorProgressEnd`，没有明暗独立的进度色字段。卡片背景与未达轨道由系统控制，图中轨道仅为辅助示意；百分比始终同时以文字表达。系统实际背景、主题和无障碍设置仍需设备检查。

预览使用 Noto Sans CJK SC，回退系统 sans；以字重、对齐和有限颜色建立层级，不套用 iOS 字体、尺寸、材质或交互惯例。只读 Apple 设计技能仅用于通用可读性原则：[Accessibility › Vision](https://developer.apple.com/design/human-interface-guidelines/accessibility) 的“Convey information with more than color alone”，[Layout › Visual hierarchy](https://developer.apple.com/design/human-interface-guidelines/layout) 的对齐与分组，以及 [Typography › Conveying hierarchy](https://developer.apple.com/design/human-interface-guidelines/typography)、[Color › Inclusive color](https://developer.apple.com/design/human-interface-guidelines/color) 的层级与对比度原则。平台行为以小米官方为准。

## 验证与限制

- SVG 使用现有 Chromium 离线渲染为 PNG，未安装新依赖、未启动服务器；提交前用 `read_image` 检查中文、边界与场景区分。
- 深灰背景与进度未达轨道只模拟系统卡片。原生背景、轨道、圆角、字体、字号、行高、卡片高度和精确像素位置由 HyperOS 模板决定；图中不是可自由绘制的应用自定义卡片。
- 未做真机、TalkBack、大字体或系统主题验证；仍需验证焦点权限、图标注册、文字截断、进度更新与结果摘要时长。点击、展开、唤起应用等实际手势由系统决定，不能保证自定义长按。
- 官方限制 `miui.focus.param` 不超过 3072 UTF-8 字节；文案应短，实际 payload 超预算时使用普通通知兜底，不承诺完整长文件名均可见。

官方依据：[模板接入示例（2142）](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2142)、[开发指南（2131）](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2131) 所链的《小米超级岛模板库 20260129》（文本组件1：31–32页；文本组件2：34–35页；识别图形：42–43页；进度组件2：48页），以及 [常见问题（2146）](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2146)“摘要态点击展开的卡片，背景色只能是深色；通知栏可以浅色或深色”及参数大小限制。
