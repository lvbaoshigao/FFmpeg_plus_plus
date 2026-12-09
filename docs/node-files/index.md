# 编写与迁移节点文件

节点文件把一张处理图保存下来，供以后修改、复用或分享。本章面向两类读者：希望从界面制作配置的用户，以及需要手写 JSON、批量生成图的开发者。目标是得到可由当前 FFmpeg++ 读取的真实 `.fppx` 文件，并知道它能否安全编辑、能否执行。

本章以当前工作区声明的 **`6.0.0-beta3+2`** 为准。当前新版是 **FPPX V3 容器**，其图文档用 CBOR 编码；它并非把旧 JSON 的 schema 版本改成 3。旧安装包是否支持 V3，仍要按实际版本核对。

## 先分清文件和图

| 对象 | 保存什么 | 如何编辑 |
| --- | --- | --- |
| 图 JSON | `nodes`、`connections`、`logicBlocks` 和扩展字段 | 文本编辑器；适合版本管理与批量生成 |
| legacy `.fppx` | 冻结的旧文件头、介绍、gzip 压缩的图 JSON | 应用只读预览，确认转换后编辑新版副本 |
| V2 `.fppx` | 历史模块容器、索引、类型 ID、CRC32，属性等仍含 JSON 文本 | 普通文件可载入当前编辑器；保存、导出使用 V3 |
| V3 `.fppx` | 显式版本头、manifest、介绍、完整图的 CBOR 模块及完整性标签 | 当前编辑器和原生后端 |

legacy 已被新版取代，不再提供旧格式的编辑流程。兼容读取器和旧条目的原格式导出仍保留，便于迁移与备份。V2 也是历史格式，但普通 V2 不需要先经过 legacy 的只读转换页。未知格式扩展可能触发另一种只读保护，详见[格式与兼容性](./formats.md)。

::: warning 后缀不是格式转换
把 `flow.json` 改名为 `flow.fppx` 仍是 JSON。导入器需要文件头、模块、长度和校验信息；必须由应用、原生后端或明确支持该版本的工具封装。
:::

## 选择一条完成路径

**从界面制作配置：**在配置库新建节点配置，添加节点和连线，保存到配置库，再导出 V3 文件。[第一张图](./first-file.md#从界面创建并保存)给出可复现的音频波形图例子。

**从文本制作配置：**编写图 JSON，检查 ID、字段和引用，再选择封装方式：

```text
图 JSON ── 当前原生后端，format_version: 3 ──→ V3 .fppx
   │
   └── 教程 Python 工具 ──→ legacy 1.2 .fppx
                              ↓ 只读预览，确认转换
                           新版可编辑副本 ──→ 导出 V3 .fppx
```

裸图 JSON 没有直接导入节点画布的通用入口。配置库虽然也接受 `.json`，该入口读取的是快捷配置 JSON，不能把本章的图 JSON 当作快捷配置导入。两种封装方法见[封装、迁移与排障](./pack-import.md)。

**迁移现有配置：**先保留原文件，再按文件族处理。legacy 先预览并转换；普通 V2 可直接打开并导出 V3；带有当前程序不能理解的可选格式信息时，保留只读原文件，使用理解该扩展的版本继续处理。

## 保存成功和执行成功分别检查

V3 的保存检查关注文档结构：ID 是否唯一、连线引用是否存在、字段类型是否正确。空图、尚未连完的图、未知节点都可以作为文档保存。

执行检查还要求媒体类型匹配、源与输出连通、节点参数可用、插件已安装并启用、实际素材与 FFmpeg 能力符合要求。**能导入或能保存，不代表能加入队列并产出媒体。**完成图后，应先用一份短素材核对结果。

配置中使用现有节点的 `type` 和参数不会创建新节点能力。插件开发见[插件教程](../plugins/index.md)，普通节点和端口操作见[节点编辑器](../nodes/index.md)。`.fppx` 也不嵌入视频、字幕、叠加图片或插件程序；分享时须另外提供资源，并重新确认路径。

## 示例与工具

| 示例 | 图 JSON | 可下载的封装文件 |
| --- | --- | --- |
| 音频生成静态波形图（推荐） | [波形图 JSON](/examples/audio-waveform.json) | [V3 文件](/examples/audio-waveform-v3.fppx) |
| 视频第 2～8 秒截取（迁移练习） | [视频截取 JSON](/examples/clip-video.json) | [legacy 1.2 文件](/examples/clip-video.fppx) |
| 音频波形图（迁移练习） | [波形图 JSON](/examples/audio-waveform.json) | [legacy 1.2 文件](/examples/audio-waveform.fppx) |
| 恒 1 控制线与分组 | [控制与分组 JSON](/examples/controlled-clip.json) | [legacy 1.2 文件](/examples/controlled-clip.fppx) |
| 插件与体积压缩组合 | [组合图 JSON](/examples/plugin-media-compress.json) | 需兼容插件和当前后端自行封装 |

[教程工具](/examples/fppx_tool.py)只用 Python 标准库，要求 Python 3.9+。它检查教程子集，并打包、解包 **legacy 1.2 节点文件**，不处理 V2、V3、快速模式或 AES。[图 JSON Schema](/schemas/pipeline-graph.schema.json)同样是编写提示，不是 V3 容器规范或完整执行校验器。

## 本章阅读顺序

1. [创建第一张图](./first-file.md)：从界面完成波形图，从文本编写视频截取配置。
2. [图文档字段参考](./schema.md)：查询节点、边、逻辑块和扩展字段。
3. [逻辑控制图与子链](./logic.md)：添加控制线、分组、循环和条件。
4. [封装、迁移与排障](./pack-import.md)：将 JSON 封装为文件，导入、转换并验证。
5. [容器格式与兼容性](./formats.md)：核对 legacy、V2、V3 的头部、模块、压缩、校验与加密。

版本背景见[版本与迁移](../reference/versions.md)，工具开发接口见[原生配置文件接口](../development/backend-api.md#配置文件接口)。

## 实现依据

- [统一文件服务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/fppx2_service.dart)：自动导入与默认 V3 导出。
- [配置库](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/config_library_page.dart)：新建、历史条目、转换与导出入口。
- [图执行器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/graph_executor.dart)：文档结构校验与执行校验的分界。
