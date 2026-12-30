# 制作主题、AI、语言、图标与技能数据包

> 本页开头的莫奈主题示例支持 Qt。其余壁纸、AI 目录、图标、技能及 Flutter AppStrings 示例属于 Flutter `main` 或共享 SDK，Qt 接受的范围见 [Qt 能力与开发](./qt-capabilities.md)。Qt 未接入的贡献会返回不支持，SDK 打包成功不表示目标宿主可启用。

数据包是只提供声明与资源的插件。它可以没有 module 和 Node_info，不需要 clang、Node.js 或 Wasm 后端在线；当前宿主仍检查清单、兼容范围、必需能力和资源，并要求启用后再选择或确认贡献。本教程按 **6.0.0-beta3+2** 工作区实现。

## 1. 从最接近的 SDK 示例开始

### Qt 莫奈配色

在 `plugin_sdk` 目录中运行以下命令可生成含浅色「青玉」和深色「暮色」的主题包。纯主题只需 Python，包内只有 `manifest.json`。

~~~sh
python3 tools/build_plugin.py --example examples/material-theme --output dist/material-theme.fppplugin --self-test
~~~

从「本地插件」导入并启用后，在插件详情或「设置 → 通用 → 插件主题」中预览配色。选择「应用主题」后，可从「莫奈取色」切换系统强调色、内置颜色和已保存的插件配色。插件升级和回退后都要重新启用。Qt 支持的配色字段见 [Qt 主题与语言](./qt-capabilities.md#主题与语言)。下文的玻璃、壁纸、AI 和其他数据包示例适用于支持相应功能的宿主。

### 其他数据包示例

从插件页“新建插件 · 导出 SDK”导出并解压，或进入仓库 plugin_sdk。以下命令均在 **SDK 根目录**执行，只需 Python 3.9+：

~~~sh
python3 tools/build_plugin.py --example examples/theme-ai --output dist/theme-ai.fppplugin --self-test
python3 tools/build_plugin.py --example examples/language-ja --output dist/language-ja.fppplugin --self-test
python3 tools/build_plugin.py --example examples/language-zh-hant --output dist/language-zh-hant.fppplugin --self-test
python3 tools/build_plugin.py --example examples/agent-skills --output dist/agent-skills.fppplugin --self-test
~~~

图标示例先生成包内小 PNG，再构建。生成脚本只用 Python 标准库，是开发者明确运行的准备步骤，builder 不会运行任意插件脚本：

~~~sh
python3 examples/icon-pack/make_icons.py
python3 tools/build_plugin.py --example examples/icon-pack --output dist/icon-pack.fppplugin --self-test
~~~

data-only 的 --self-test 表示验证声明及引用资源，没有隐藏的 Wasm 自测。通过 builder 不等于通过所有宿主语义检查或完整图片解码，导入后仍要按本页逐类验证。

## 2. 建立自己的包身份和能力要求

复制所需示例目录，先修改根部 id 和 Basic_info 的 Name、Version、Summary、Author，再修改贡献内容。发布自己的包不要沿用 org.ffmpegpp.examples 身份；相同 ID 安装新版本必须严格提高 Version。

根部 format_version 与 api_version 保持 1，app_version 按实际验证的构建填写，例如 >=6.0.0-beta3 <7.0.0。仓库旧示例保留的 beta2 范围只是声明，不表示 beta2 已含插件。新增数据字段使用以下能力声明，builder 会检查新数据包的对应声明：

| 清单字段 | required_capabilities 项 | 实际作用 |
| --- | --- | --- |
| languages | plugin_languages.v1 | 只声明插件显示文本支持哪些 locale |
| language_packs | language_packs.v1 | 提供宿主 AppStrings 翻译 |
| icon_packs | icon_packs.v1 | 静态应用图标替换 |
| skill_packs | agent_skills.v1 | 可导入 AI 指令文本 |
| themes 中的 wallpaper | theme_wallpaper.v1 | 包内壁纸与宿主副本导入 |

可将多项合并为一个去重 required_capabilities 数组。themes、ai_configs、language_packs、icon_packs、skill_packs 各最多 64 个对象；languages 最多 32 个规范化后不重复标签。

## 3. 制作主题与壁纸

打开 theme-ai 示例，先只改一个明确可见选项，例如完整主题预设、强调色与字号。下面对象放入根部 themes 数组：

~~~json
{
  "kind":"ffmpegpp.theme","schema_version":1,"id":"my-blue",
  "name":{"zh":"我的蓝色主题","en":"My Blue"},
  "values":{"theme_preset":"frosted","theme_color":"#FF3870B8","font_size":14}
}
~~~

主题可选择已有的液态玻璃、磨砂或 Miuix 预设、卡片材质、亮暗模式、字体显示、动态取色、动画与导航选项。字体名选择宿主已有字体，不安装字体。完整 token、数值边界和兼容字段见[主题 API](./api.md#主题预设)。

旧 glass/border/style 微调会归一到完整预设。导入预览的 normalizations 展示声明值与有效值；写新主题优先用完整 theme_preset/card_material，确认后检查实际外观，不能宣称每个旧微调值都独立保留。

需要壁纸时，把一张静态 PNG/JPEG/WebP 放在该示例目录的 assets 内，并在主题对象增加：

~~~json
{"wallpaper":{"path":"assets/wallpaper.webp"}}
~~~

这是对象中的字段片段。根部增加 theme_wallpaper.v1，values 可以保留背景透明度等设置；仅有壁纸时 values 可为空。builder 会自动收集封面、wallpaper.path 与所有图标引用，缺资源、越界路径、符号链接、大小写冲突或超预算会失败，不需要手工另打一份不一致的 ZIP。

壁纸在插件 ZIP 中单文件最多 8 MiB；源图最多 32 × 1024 × 1024 像素。宿主继续解码、验证单帧并优化为 PNG，具体预算见[安全说明](./security.md#壁纸主题)。验证顺序：导入并启用 → 点击主题名 → 检查差异 → 取消一次并确认设置没变 → 重新预览并确认 → 检查外观 → 禁用插件并确认已应用的宿主背景副本仍可使用。

## 4. 制作 AI 供应商与模型目录

把目录对象放入 ai_configs。先使用虚构端点练习结构，发布前替换为你实际验证且能公开分发的服务信息；不要在包里放 Key：

~~~json
{
  "kind":"ffmpegpp.ai-config","schema_version":1,"bundle_id":"my-models",
  "name":{"zh":"模型目录","en":"Model catalog"},
  "profiles":[{"source_id":"demo-provider","profile":{
    "name":"Example Provider","provider":"openai","api_url":"https://api.example.org/v1",
    "api_path":"/chat/completions","models":[{"id":"example-chat","capabilities":["chat"]}]
  }}]
}
~~~

bundle_id 表示目录来源，source_id 表示目录中的供应商项，不是本机 UUID。目录支持 openai/anthropic 协议，白名单包含端点、请求方式、模型、能力、模态和有限默认参数；完整字段见[AI API](./api.md#ai-目录结构)。api_key、api_keys、custom_headers、proxy_url 等字段拒绝。

启用后点目录名称，查看新增数量和差异。默认导入本机独立供应商并禁用，不切换活动供应商。需要合并时，显式映射到本机目标；目标协议、端点和请求方式需一致，不得带自定义头或代理。合并只追加缺失模型，保留现有模型设置和凭据；预览后本机配置变化，需要重新预览。

测试新增、取消、重复导入及合并，确认旧配置未被覆盖。解析与导入不会访问服务端，导入成功也不表示端点或模型可用；在正常 AI 设置中填写真实 Key、启用并测试。用户也能在设置直接导入同一 ffmpegpp.ai-config JSON，不必包装为 .fppplugin。

## 5. 制作界面语言包

复制 language-ja 或 language-zh-hant。最小可打包清单如下：

~~~json
{
  "format_version":1,"id":"org.example.japanese","api_version":1,
  "app_version":">=6.0.0-beta3 <7.0.0",
  "Basic_info":{"Name":"日本語","Version":"1.0.0","IsPreview":true,"Summary":"日本語の表示例"},
  "languages":["ja"],
  "required_capabilities":["plugin_languages.v1","language_packs.v1"],
  "language_packs":[{
    "kind":"ffmpegpp.language","schema_version":1,"locale":"ja","name":"日本語",
    "fallback":"en","direction":"ltr",
    "strings":{"navProjects":"プロジェクト","settingsTitle":"設定","aiModelCount":"{n} 個のモデル"}
  }]
}
~~~

strings 使用 SDK reference/language-strings.json 中的 AppStrings getter 名。支持部分翻译：**省略 key 才会回退，空字符串会显示为空**。aiModelCount/aiSearchResultsCount 保留 {n}；aiSearchingHint/aiNoSearchResultsHint 保留 {q}，宿主在使用时替换。

locale 规范化示例 ZH_hAnt_tw → zh-Hant-TW，规范化后不能重复。每包 strings 1–4096 项、单条最多 8192 个 UTF-16 code unit，紧凑 UTF-8 JSON 总计 192 KiB；清单还有 256 KiB 总预算。fallback 只接受 en/zh，direction 可为 ltr/rtl，详细字段见[语言 API](./api.md#语言包)。

构建并启用后，在卡片点击语言名，或在设置选择界面语言；另可独立设置“插件语言”，用于插件名称、表单及请求 locale。检查已译、缺译和参数文本，再禁用包检查回退。相同 locale 的多个插件按 pluginId 排序取首包，不能依赖后包补齐前包。扩展只覆盖 AppStrings 使用处，部分界面仍硬编码，不承诺整应用已翻译。

## 6. 制作图标包

在 icon-pack 示例内运行小图生成脚本，把下列对象放入 icon_packs：

~~~json
{"kind":"ffmpegpp.icon-pack","schema_version":1,"id":"my-icons",
 "name":{"zh":"我的图标","en":"My icons"},
 "icons":{"settings":"icons/settings.png"}}
~~~

icons 的 key 是不带 .svg 的 TablerGlyph 文件名；不是 Material 图标代码点或任意 Widget 名。未知未来 key 可保留，但当前未用到就不生效。value 指包内静态 PNG/JPEG/WebP，不接受 SVG、GIF 或动画。每图最多 512 KiB、每边最多 1024 像素；每个图标包 1–128 项，按条目累计最多 4 MiB，同图重复引用重复计量。

构建时检查 ZIP 含引用图片；启用后点击包名确认应用，或在设置的图标包选择器选择。检查被替换图标、未覆盖图标及禁用回退；实际选择身份为 pluginId/pack.id。容器、签名或尺寸通过不等于图片完整解码成功，宿主选择时还会解码；失败回退内置图标并报告错误。名称与字段限制见[图标 API](./api.md#图标包)。

## 7. 制作 Agent 技能包

把技能包对象放入 skill_packs：

~~~json
{"kind":"ffmpegpp.agent-skills","schema_version":1,"id":"media-review","name":"媒体检查",
 "skills":[{"id":"explain-plan","name":"先解释计划","description":"说明媒体转换取舍",
 "instructions":"先根据已知输入说明所选媒体流、输出格式和质量取舍，再提出必要的处理步骤。"}]}
~~~

正文是数据，不是可执行代理插件。每包 1–32 条，单条 instructions 至多 32 KiB，合计 128 KiB；包与条目不允许 enabled。用户预览后导入为宿主独立副本，新增项默认禁用，同 ID 已存在则保留原项。只有用户在设置启用后才附加到 AI 请求；不会运行脚本或扩大工具、文件、网络权限。禁用/卸载来源插件不删除导入副本。

测试导入预览、取消、重复 ID 跳过、新项默认关闭、启用/关闭，以及插件禁用后的副本保留。用户还可在设置直接导入技能 JSON、SKILL.md 或技能 ZIP。最小 SKILL.md：

~~~markdown
---
name: explain-plan
description: Explain the requested media conversion.
---
Explain the selected streams, output format and expected tradeoffs using the information already available.
~~~

ZIP 只读取 SKILL.md，不运行或提取伴随脚本；allowed-tools 等未知元数据不会授予工具。输入/展开大小与 ID/文本限制见[技能 API](./api.md#agent-技能包)。

## 8. 验证并发布

在 SDK 根目录执行既有回归：

~~~sh
python3 -m unittest discover -s tests -v
~~~

builder 与数据回归只依赖标准库；完整 Schema 回归需要可选 jsonschema，缺失时明确跳过。本轮本机验证 17 项中 13 项运行通过、4 项因该库缺失跳过；8 个内置示例已成功构建，见[SDK 验证记录](./sdk.md#本轮验证与实际边界)。不要把可选项跳过写成完整 Schema 已通过。

每类贡献都按上面操作在目标宿主核对预览、取消、确认、禁用、卸载和资源失败，记录宿主版本与未覆盖平台。发布 .fppplugin 即可，不携带编译器、应用运行时或凭据。包限制及兼容行为见[安全说明](./security.md)，市场资源来源和命名见[市场](./marketplace.md)。

源码与示例：[主题/AI 解析](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_contributions.dart)、[语言](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_language_pack.dart)、[图标](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_icon_pack.dart)、[技能](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_skill_pack.dart)、[SDK 示例目录](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk/examples)。另有既有[语言、图标与技能专题](../development/plugin-data-packs.md)供维护者对照。
