# 开发语言、图标与技能数据包

本指南面向插件作者，说明如何用 SDK 制作、打包和验证无需 WASM 的语言、图标与 AI 技能扩展。节点执行与 ABI 见[插件 API](../plugins/api.md)，主题和 AI 目录的确认流程见[贡献教程](../plugins/contributions.md)。以下描述当前开发工作区，不代表历史发行版已经支持新增能力。

## 从示例打包

从应用插件页导出 SDK，或进入仓库的 plugin_sdk 目录。只需 Python 3.9+；这些示例没有 module、不需要 clang、Node.js 或 WASM 后端在线。

~~~sh
python3 tools/build_plugin.py --example examples/language-ja --output /tmp/language-ja.fppplugin
python3 tools/build_plugin.py --example examples/language-zh-hant --output /tmp/language-zh-hant.fppplugin
python3 tools/build_plugin.py --example examples/agent-skills --output /tmp/agent-skills.fppplugin
python3 examples/icon-pack/make_icons.py
python3 tools/build_plugin.py --example examples/icon-pack --output /tmp/icon-pack.fppplugin
~~~

Windows 可将 /tmp 输出改为本地 dist 目录。图标生成脚本只使用 Python 标准库，生成一个 16×16 PNG；导出的 SDK 保留脚本，无需下载图片。仓库内另保留同一小图 fixture。生成脚本需要先运行，builder 不执行插件附带的脚本。

复制所需示例，修改插件 ID、版本、名称和说明。安装到当前宿主后，先核对贡献内容，再启用插件并在设置页选择语言或图标。技能和 API 配置需单独确认导入，其宿主副本默认禁用。

## 清单和能力协商

保留 format_version=1 和 api_version=1。原有清单可以继续使用；不声明节点时可省略 module 和 Node_info。以下是可直接打包的最小日语语言包清单：

~~~json
{
  "format_version": 1,
  "id": "org.example.japanese",
  "api_version": 1,
  "app_version": ">=6.0.0-beta2 <7.0.0",
  "Basic_info": {
    "Name": "日本語",
    "Version": "1.0.0",
    "IsPreview": true,
    "Summary": "日本語の表示例"
  },
  "languages": ["ja"],
  "required_capabilities": ["plugin_languages.v1", "language_packs.v1"],
  "language_packs": [{
    "kind": "ffmpegpp.language",
    "schema_version": 1,
    "locale": "ja",
    "name": "日本語",
    "fallback": "en",
    "direction": "ltr",
    "strings": {"navProjects": "プロジェクト", "settingsTitle": "設定"}
  }]
}
~~~

app_version 是作者的兼容声明，应按实际验证的构建调整。必需能力与版本范围共同构成安装、启用门槛；未知能力不会降级成忽略贡献。

| 清单字段 | 类型与上限 | required_capabilities |
| --- | --- | --- |
| languages | 至多 32 个 locale tag，规范化后不得重复 | plugin_languages.v1 |
| language_packs | 至多 64 个语言 envelope 对象 | language_packs.v1 |
| icon_packs | 至多 64 个图标 envelope 对象 | icon_packs.v1 |
| skill_packs | 至多 64 个技能 envelope 对象 | agent_skills.v1 |

languages 表示插件声明支持的语言；实际宿主界面译文来自 language_packs。locale 与 normalizePluginLocale 一致：首段 2–8 个字母，后续为 1–8 位字母数字子标记，总长至多 63；下划线转连字符，语言小写、script 首字母大写、两字母 region 大写。例如 ZH_hAnt_tw 归一为 zh-Hant-TW，不能再同时声明 zh-Hant-TW。

## 编写语言包

语言 envelope 仅接受 kind、schema_version、locale、name、fallback、direction、strings。kind 固定 ffmpegpp.language，schema_version 固定 1；name 为 1–120 字符的非空名称。fallback 仅 en 或 zh，省略时为 en。direction 为 ltr 或 rtl；省略时 ar/fa/he/ur/ps/dv/yi 使用 rtl，其余使用 ltr。

strings 中的 key 对应 AppStrings 的 String getter 名称。SDK 的 reference/language-strings.json 列出当前 298 个 getter 和下列参数方法；宿主源码是最终参考。支持部分翻译，缺失 key 使用内置 fallback。空字符串是有效译文，会显示为空；要沿用内置文本请省略 key。

| 参数方法 key | 必须保留的替换占位符 | 例子 |
| --- | --- | --- |
| aiModelCount | {n} | {n} 個のモデル |
| aiSearchResultsCount | {n} | {n} 件の検索結果 |
| aiSearchingHint | {q} | 「{q}」を検索中… |
| aiNoSearchResultsHint | {q} | 「{q}」の検索結果はありません |

strings 须含 1–4096 项；key 匹配 ^[A-Za-z][A-Za-z0-9_]{0,127}$，单条文本可为空、至多 8192 个 UTF-16 code unit、不得含 NUL。整个 strings 对象紧凑序列化后的 UTF-8 JSON 至多 192 KiB，键名和 JSON 结构也计入预算。清单本身还受 256 KiB 上限约束。

启用插件后，语言自动进入设置选项；禁用或卸载后恢复可用的内置语言。多个插件提供同一规范化 locale 时，按 pluginId 排序后的首个包优先，不能依赖后一个包补齐前一个包的字符串。此扩展覆盖 AppStrings 路径；部分界面仍有硬编码文本，不能宣称全应用已完成翻译。

## 编写图标包

~~~json
{
  "kind": "ffmpegpp.icon-pack",
  "schema_version": 1,
  "id": "my-icons",
  "name": {"en": "My icons", "ja": "アイコン", "zh-Hant": "圖示"},
  "icons": {"settings": "icons/settings.png", "folder-open": "icons/folder-open.webp"}
}
~~~

将此对象放入清单 icon_packs。id 至多 64 字符，匹配 ^[a-z][a-z0-9_-]*$。name 可用字符串或 1–32 项 locale map，每个名称 1–120 字符，不得空白或包含控制符，规范化后重复的 locale 会被拒绝。显示名称按完整 locale、父标签、en、首项顺序回退。

icons 含 1–128 项，key 是不带 .svg 的 TablerGlyph 文件名，至多 64 字符、匹配 ^[a-z0-9]+(?:-[a-z0-9]+)*$。允许未来的未知 glyph key；缺少替换图标时保留宿主图标。value 必须指向包内静态 PNG、JPEG 或 WebP；不接受 SVG 或动画。

每张图至多 512 KiB，每边 1–1024 像素；每包图片合计至多 4 MiB，按 icons 条目累计，同一文件重复引用也重复计入。所有图片都必须进入 .fppplugin。宿主选择身份是 pluginId/pack.id；禁用、卸载、资源读取失败或清除选择后使用内置图标。

builder 自动收集图标资源、Basic_info.Icon 封面和主题 wallpaper.path。它会拒绝缺失文件、符号链接、目录穿越、保留设备名、大小写冲突路径及超预算文件。相同的精确资源路径可被多项贡献共享，只在 ZIP 中保存一份。可移植路径仅使用 ASCII 字母、数字、下划线、点、连字符和斜杠；禁止绝对路径、反斜线、盘符、空/点目录段、末尾点、空格、URL 查询和百分号编码。

## 编写技能包或单独导入技能

~~~json
{
  "kind": "ffmpegpp.agent-skills",
  "schema_version": 1,
  "id": "media-review",
  "name": "Media review",
  "skills": [{
    "id": "explain-plan",
    "name": "Explain the conversion",
    "description": "Review the user's requested media conversion.",
    "instructions": "Explain the selected streams, output format and expected tradeoffs using the information already available."
  }]
}
~~~

将此对象放入 skill_packs。envelope 仅接受上图五个字段。包和技能的 id 匹配 ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$，至多 128 个 UTF-8 字节；name 为非空字符串、至多 256 个 UTF-8 字节。每个技能仅接受 id/name/description/instructions；description 可省略为 ""、至多 4096 个 UTF-8 字节；instructions 必需且非空、每条至多 32 KiB。所有文本禁止 NUL。每包 1–32 条，技能 id 不得重复，正文合计至多 128 KiB。包内不允许 enabled 字段。

在设置页确认导入后，技能成为宿主持有的独立副本，默认禁用。用户启用后，正文仅附加到 AI 提示词；不会执行脚本、赋予新工具、扩大文件/网络权限或绕过现有确认。插件停用不删除用户已导入并编辑的技能副本。

设置页也接受单独的 SKILL.md 和 ZIP，ZIP 中只读取技能文档，不运行伴随脚本。最小文档如下：

~~~markdown
---
name: explain-plan
description: Explain the requested media conversion.
---
Explain the selected streams, output format and expected tradeoffs before execution.
~~~

单独 API JSON 使用现有 ffmpegpp.ai-config envelope，与清单 ai_configs 中的对象相同。先预览供应商/模型差异，再确认导入；凭据仍在宿主正常 AI 设置中管理，不能放进数据包。

## 主题字段与壁纸

主题沿用 ffmpegpp.theme、schema_version=1，values 至多 64 项。新增字段如下；精确约束见[主题 Schema](/schemas/theme.schema.json)。

| 字段 | 接受值 |
| --- | --- |
| theme_preset | liquidGlass（液态玻璃） / material（莫奈）。兼容旧值 frosted、miuix |
| canvas_bg | global / gray / black / white |
| card_material | liquidGlass / transparentLiquidGlass / frosted / solid |
| dark_mode、disable_animations、use_dynamic_color、nav_auto_hide、mobile_nav_hide_labels | bool |
| font_size | 12–24 的有限数值 |
| font_weight_index | 0–4 的整数；font_weight 是兼容别名，两者同时提供必须相同 |
| font_family | 非空、至多 120 字符，不含控制符；选择宿主可用字体，不从包里执行字体安装 |
| mobile_nav_placement | auto / bottom / left / right |
| mobile_bottom_action_side | left / right |

在 Android 上，选择莫奈会保留玻璃参数供切回时使用。单独声明 canvas_bg 只修改节点画布。提供 theme_color 时默认启用自定义配色，显式设置 use_dynamic_color 为 true 会在 Android 12 及以上优先应用动态配色。旧版玻璃与边框参数会归一为完整预设。用户可在预览中展开“查看设置变更”，确认后再应用。

wallpaper 仍是 {"path":"wallpaper/background.png"}，应声明 theme_wallpaper.v1，静态 PNG/JPEG/WebP 单文件至多 8 MiB、源图至多 32 兆像素，宿主继续执行实际解码和优化。

## 验证与交付

在 SDK 根目录先运行图标生成脚本，再运行标准库回归：

~~~sh
python3 examples/icon-pack/make_icons.py
python3 -m unittest discover -s tests -v
~~~

可选的完整 Draft 2020-12 schema 回归需要在独立环境安装 jsonschema。未安装时只跳过 schema 测试；builder 自身无此第三方依赖。打包时的图片校验是容器、签名、尺寸与预算检查，仍须在目标宿主实际导入，验证完整图片解码、设置选项、缺译回退、禁用与卸载行为。数据包的 --self-test 执行声明和资源校验；WASM 用例仍由 Node.js 执行。

仓库维护者在更新 SDK 源文件与同步列表后，于仓库根目录运行：

~~~sh
python3 plugin_sdk/tools/sync_assets.py
python3 plugin_sdk/tools/sync_assets.py --check
~~~

同步会生成 Android 内置资源和公开 Schema。不要手改 docs/public/schemas。检查导出的 SDK 包含新 schema、示例、语言 key 参考和图标生成脚本，再使用导出的文件重新构建；历史站点 .fppplugin 下载不会随同步自动重编译。
