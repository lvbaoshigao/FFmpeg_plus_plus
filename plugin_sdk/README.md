# FFmpeg++ Plugin SDK v1

This SDK builds freestanding WebAssembly plugins and data-only theme, language, icon, AI catalog and agent-skill packages. It does not bundle a compiler, Flutter, FFmpeg, libc, WASI or any platform credentials.

中文数据包快速上手见下方；完整操作见[语言、图标与技能开发指南](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/docs/development/plugin-data-packs.md)。

## Install a compiler

Start at the [WebAssembly developer guide](https://webassembly.org/getting-started/developers-guide/). WebAssembly is a target/specification, not one universal compiler installer. For C/C++ use LLVM clang plus wasm-ld, the official [WASI SDK releases](https://github.com/WebAssembly/wasi-sdk/releases), or the [Emscripten SDK installation guide](https://emscripten.org/docs/getting_started/downloads.html).

For WASI SDK set WASI_SDK_PATH to the extracted directory. For Emscripten run its documented emsdk installation/activation steps, then set EMSDK or pass its upstream/bin/clang executable. This SDK intentionally calls clang directly with --target=wasm32 -nostdlib: ordinary WASI executables, Emscripten JS glue, browser APIs, _start and _initialize are not part of FFmpeg++ Plugin ABI v1.

Python 3.9+ is needed for packaging. Node.js is required when a build runs WebAssembly self-tests (explicitly or through an example's selftest.json); it is not needed for compilation-only builds and is never a runtime dependency of FFmpeg++.

## Compile, test and package

From this SDK directory:

~~~sh
python3 tools/build_plugin.py --self-test
~~~

Windows PowerShell:

~~~powershell
py -3 tools/build_plugin.py --clang "C:/tools/wasi-sdk/bin/clang.exe" --self-test
~~~

When LLVM exposes only a versioned linker, pass --wasm-ld /path/to/wasm-ld-19. Compiler paths are passed as process arguments, never shell commands. Builds fail on compiler/test errors; no downloads happen automatically.

Output: dist/audio-gain.fppplugin. The script generates metadata constants from examples/audio-gain/manifest.json in a temporary build directory, then removes that directory. To retain a raw module and requests:

~~~sh
python3 tools/build_plugin.py --output dist/audio-gain.fppplugin --emit-wasm dist/audio-gain.wasm --self-test --fixtures dist/selftest.json
~~~

The SDK also includes a Video Flip node that exercises the host's video.flip operation and a declarative select field:

~~~sh
python3 tools/build_plugin.py --example examples/video-flip --output dist/video-flip.fppplugin --self-test
~~~

The script's core flags are --target=wasm32 -nostdlib -fno-builtin with --no-entry, a bounded memory maximum and no automatic initializer export. LLD exports local memory as memory by default; the builder omits the newer --export-memory option to support Ubuntu 22.04's LLD 14. The self-test verifies the memory export. Every business export is void(void). Only ffmpegpp.request_read and ffmpegpp.response_write imports are allowed. See include/ffmpegpp_plugin.h and schema/manifest.schema.json. Schema validation in an editor is useful; the application's stricter semantic validation is authoritative.

### Bounded JSON and FFmpeg-plan helpers

`include/ffmpegpp_json.h` provides bounded views over the caller-owned JSON buffer (`fpp_json_doc`, `fpp_json_value`): `fpp_json_parse`/`root`, object and dotted-path lookup, array accessors, and typed `i32`, `i64`, number, bool and UTF-8 string getters. Strings decode into a caller-owned buffer whose capacity includes the final NUL; invalid UTF-8 and embedded NUL are rejected. `fpp_host_capabilities_init` reads the request's host object; `fpp_host_supports_operation`, `fpp_host_supports_ffmpeg_option` and `fpp_host_supports_ffmpeg_filter` check the advertised lists.

`include/ffmpegpp_ffmpeg.h` writes the exact `ffmpeg.execute` JSON result into a caller-owned buffer. Initialize a plan, attach parsed host capabilities, then append argument strings or option/value pairs. `fpp_ffmpeg_plan_add_filter` is a convenience for simple video `-vf`; use `fpp_ffmpeg_plan_add_option` for audio `-af` or `-filter_complex` graphs. `fpp_ffmpeg_plan_write`/`end` return the JSON length, and `fpp_ffmpeg_plan_respond` writes it through the ABI. The helper bounds the caller buffer and argument count and offers capability prechecks; the backend remains authoritative for the complete filter grammar, UTF-8 capability byte limits and final validation. These plan APIs do not accept input/output paths; the host binds the single node-chain input and output. Keep filter construction and business behavior in your plugin source.

### 中文：三个媒体分析续调示例

[ffmpegpp_media_analysis.h](include/ffmpegpp_media_analysis.h)提供freestanding C/C++有界能力校验、三个完整请求writer、关联响应校验和普通十进制格式化。format_version/api_version保持1，两个ABI import不变；media.analyze是受限续调method，不是新operation。包声明media_analysis.v1与应用范围>=6.0.0-beta3 <7.0.0；宿主还须有真实后端探测和本次输入绑定。它不授予媒体文件读写、路径、日志或字节访问。

从SDK根目录执行：

~~~sh
python3 tools/build_plugin.py --example examples/loudness-normalize --output dist/loudness-normalize.fppplugin --emit-wasm dist/loudness-normalize.wasm --self-test --fixtures dist/loudness-normalize-selftest.json
python3 tools/build_plugin.py --example examples/silence-trim --output dist/silence-trim.fppplugin --emit-wasm dist/silence-trim.wasm --self-test --fixtures dist/silence-trim-selftest.json
python3 tools/build_plugin.py --example examples/auto-crop --output dist/auto-crop.fppplugin --emit-wasm dist/auto-crop.wasm --self-test --fixtures dist/auto-crop-selftest.json
~~~

三个包各有独立节点与参数，公共业务位于[adaptive_media.h](examples/common/adaptive_media.h)，复制开发时保留该相对目录。每轮先检查host.capabilities/host.media_analysis及最终host.operations/host.ffmpeg；首轮返回分析请求，续调新实例验证stage、ID、ok、analyzer/stream、状态和测量，再生成计划。所有JSON view借用当前请求缓冲区，不可跨调用保存。writer返回负值时length为0，不得提交部分JSON；stage是1..64 UTF-8字节无控制符文本，dual_mono只接受int 0/1。decimal格式化保留至9位小数，无locale或指数，容量含便利NUL，输出length不含NUL。

- [Loudness Normalize](examples/loudness-normalize/README.md)：整轨五测量动态写入measured_I/TP/LRA/thresh/offset，不使用固定业务测量；no_result报错，不回退单遍。
- [Silence Trim](examples/silence-trim/README.md)：只裁首尾，内部停顿保留；无首尾静音复制，全静音错误。
- [Auto Crop](examples/auto-crop/README.md)：有界不同PTS取样，使用内容包围矩形；无黑边、样本不足或不安全方案复制。只保证已取样帧，不能证明未采样瞬间无内容。

selftest.json明确标为synthetic，分别87/73/86例，每步创建新Wasm实例，显式提供原请求+continuation+host_response。测试器只运行guest，不执行真实media.analyze/FFmpeg；这些用例覆盖动态测量、能力缺失、失败、坏状态、参数/缓冲边界，不能替代目标宿主媒体/FFI/取消/发布验证。原Media Toolkit的audio_normalize仍为单遍目标滤镜。

上限为同轮3次分析、120000ms单次/240000ms累计墙钟（暂停仍计时），与旧I/O共享16个唯一ID；请求4096、状态8192、回复16384/累计49152字节，深度16，后端可更小。分析区段独立于guest/I/O time_ms但不刷新旧账本，超时/预算/取消终止整轮。完整字段、有限范围、错误与no_result分支见[media-analysis Schema](schema/media-analysis.schema.json)；跨字段等式、几何、UTF-8字节/深度和累计预算由宿主/helper独立校验。

### C/C++ source files and self-tests

The builder accepts `.c`, `.cc`, `.cpp` and `.cxx` sources. C++ uses C++17 in freestanding mode without the C++ standard library, exceptions or RTTI; write plugin business logic in the WASM guest, not a native DLL/SO. Select sources with repeatable `--source <relative-path>` flags; if none are supplied, `build.json`'s `sources` list is used, falling back to `plugin.c` when no source list is configured. Explicit `--source` values override the configuration file. Source paths are relative to the selected example directory.

An example may include `selftest.json`; when present, the builder automatically selects and runs it. `--test-cases <json-path>` selects a different suite. The JSON may be a `cases` array or an object containing that array (up to 1 MiB, 1–1024 cases). A single-call case contains `name`, `entry`, `request` and expected `response` (`expected_response` is also accepted). A sequence case uses `name` and a `steps` array of 1–128 calls; each step has those call fields and may inherit `entry` from its case. Supply each continuation request explicitly: every call, including each sequence step, creates a fresh WebAssembly instance. Metadata is always checked independently against the manifest, even with a custom suite.

`--self-test` enables the ABI smoke test for examples without a case file. Node.js is required whenever a test suite runs, but not for compilation-only builds. `--fixtures <path>` saves the tested case set with `api_version` and `plugin_id` from the manifest for native runtime tests.

From the SDK directory, compile and test the bundled multi-node media example (the `build.json` and `selftest.json` are discovered automatically):

~~~sh
python3 tools/build_plugin.py --example examples/media-toolkit --output dist/media-toolkit.fppplugin --emit-wasm dist/media-toolkit.wasm --self-test --fixtures dist/media-toolkit-selftest.json
~~~

Repeat `--source plugin.cpp --source filters.c` to override the example's configured sources, or pass `--test-cases path/to/cases.json` to select an external JSON case file. See `examples/media-toolkit/` for `video_tone`, `audio_normalize` and `audio_waveform`.

### Plugin identity and icon

`Basic_info.Author` is an optional display name (up to 120 characters). `Basic_info.Icon` is an optional relative path to a package-owned PNG, JPEG, WebP or GIF image. Add that image inside the example directory; the builder includes it in the `.fppplugin` archive and rejects unsafe paths, symlinks, invalid image signatures, and files larger than 512 KiB. Keep artwork compact and square for the best result in the plugin manager. Example:

~~~json
{
  "Basic_info": {
    "Name": "My plugin",
    "Version": "1.0.0",
    "IsPreview": false,
    "Summary": "A short description.",
    "Author": "Example Studio",
    "Icon": "assets/plugin-icon.png"
  }
}
~~~

### Localized display text and host language

Keep the required legacy strings as defaults. Add optional `localizations`
maps to `Basic_info` (`Name`, `Summary`), node declarations (`name`, `fun`),
and field declarations (`label`). Example:

~~~json
{
  "Basic_info": {
    "Name": "My plugin", "Version": "1.0.0", "IsPreview": false,
    "Summary": "Default description.",
    "localizations": {
      "zh": {"Name": "我的插件", "Summary": "中文说明。"},
      "en": {"Summary": "English description."}
    }
  }
}
~~~

Each map has at most 32 locale keys. Tags use a 2–8 letter base language,
optional 1–8 letter/digit subtags separated by hyphens or underscores, and at
most 63 characters. The host normalizes case and separators (e.g.
`zh_hant_TW` becomes `zh-Hant-TW`). Text fields retain the limits of their
legacy counterparts; translations cannot add IDs, parameter values, bounds,
permissions or executable UI. Display fallback is per field: exact locale,
parent tags, `en`, then the original string. A host may support fewer UI
languages than a plugin declares.

All four business requests include `host.language` (base language) and
`host.locale` (full normalized tag). They are captured once per logical
invocation, including its continuation rounds. The next invocation observes
the latest UI language. Existing operation/FFmpeg capability fields remain in
`host`. Use `fpp_json_lookup` with `FPP_HOST_LANGUAGE_PATH` or
`FPP_HOST_LOCALE_PATH` from `ffmpegpp_plugin.h`, then
`fpp_json_get_string` to read them. Older hosts may omit both fields; retain
a default language. The optional common context is described by
`schema/request.schema.json`; existing per-entry and capability fields are
permitted by that schema. No new WASM import or export is needed.

Effective plugin settings are injected at the top-level `settings` request path,
not under `host`; the host replaces caller-supplied values. Use
`FPP_SETTINGS_PATH` with `fpp_json_lookup`. Host feature negotiation is the
host-owned `host.capabilities` list (`FPP_HOST_CAPABILITIES_PATH`); optional
`host.file_context` and `host.optional_output` maps are compatibility hints,
not substitutes for the capability list.

`Basic_info`, `Node_info` and `Node_editor_add` must return the same canonical
metadata and complete translation maps as the manifest, independent of the
request language. The builder generates these constants from the manifest.
Existing manifests without translations remain valid. Older application
versions reject unknown manifest fields, so packages using `localizations`
must set `app_version` to a release that supports this additive manifest
extension. ABI `api_version` and `format_version` remain 1; do not change
node IDs, parameter meanings, or schema versions for display-only changes.

## 声明宿主节点和界面扩展

[Studio Tools 示例](examples/studio-tools/manifest.json)包含两个视频节点、翻转方向设置、日语界面词条和月夜主题。示例没有 WASM 模块。在 SDK 根目录运行以下命令即可打包。

~~~sh
python3 tools/build_plugin.py --example examples/studio-tools --output dist/studio-tools.fppplugin --self-test
~~~

在 Qt 或 Android 的插件页导入并启用示例。添加“画面裁切”后绑定有尺寸信息的视频，打开可视化裁切窗口，拖动选区并应用。取消时保留原参数。选择“镜像翻转”之前可以先在插件设置中选择翻转方向，现有节点的参数保持不变。

| 清单字段 | 宿主行为 |
| --- | --- |
| `platforms` | 省略时适用所有系统。声明后必须是非空、无重复的列表，取值为 `windows`、`linux`、`macos`、`android`。例如 `["windows"]` 仅支持 Windows。系统不兼容时，明确确认风险后只能保存包，禁止启用。强装不跳过版本、能力或文件校验。 |
| `settings` | 在 `required_capabilities` 添加 `settings.v1`。使用 `schema_version` 1，`name` 为可选分组名。字段支持布尔、整数、数值、字符串和选择。字段 `localizations` 可翻译 `label`。同名且符合约束的设置可用作新宿主节点的默认值。 |
| `Node_info[].host_action` | 在 `required_capabilities` 添加 `host_nodes.v1`。该包省略 `module`，每个节点声明一个宿主操作，一个视频输入和一个视频输出。宿主校验参数并生成转码计划。 |
| `video.crop` | 需要四个整数字段 `crop_x`、`crop_y`、`crop_w`、`crop_h`。左上角坐标从 0 开始，宽高为正数，选区须在源画面内。 |
| `video.flip` | 需要一个 `select` 字段 `axis`。选项为 `horizontal` 和 `vertical`，存储值不随显示语言变化。 |
| `Node_info[].editor` | 声明 `visual_crop` 后复用宿主裁切窗口，一次写入四个裁切字段。具有相同字段的 WASM 视频节点也可单独声明此编辑器及 `host_nodes.v1`。WASM 执行仍受各端运行时限制。 |

语言包使用 `language_packs.v1`，插件自身的语言列表使用 `plugin_languages.v1`。Qt 将支持的界面文本映射到 SDK 的字符串键，其他文本按内置语言回退。不同插件可以提供同一语言。主题、语言包和设置在启用后可选，安装不会自动切换主题或语言。

两端的 `themes[].values` 均可指定两个莫奈种子色、`page_color`、`surface_color`、`raised_color`、`text_color`、`muted_color`、`outline_color`、`accent_color`、`selection_color`、`focus_color`。颜色采用不透明的 `#FFRRGGBB`。`card_radius` 和 `control_radius` 为 0 到 32 的整数。`pure_black_background` 控制暗色模式下的纯黑背景。宿主可为可读性调整颜色。安卓还会保留显式的玻璃强度、卡片透明度和边框参数，莫奈预设保留用户之前的玻璃调节值。

## Host execution support

The Qt host currently executes the two declarative `video.crop` and `video.flip` operations from Studio Tools. A user can open the shared crop window through the declared `visual_crop` editor. Qt also provides supported themes, language packs, settings and validated WASM metadata in the node editor. General WASM node execution and host-request continuations still need a Qt queue adapter. WASM nodes remain editable and saveable, with an explicit error when queued.

The native backend includes bounded FFmpeg plans and loudness, silence and crop analysis. These facilities require host integration before a guest can use them through a Qt task. The [Qt host availability table](../qt_app/plugins/API.md#qt-host-tool-availability) lists the current coverage and software tools that have no plugin interface.

### Run a WASM example on a host with an execution adapter

The following flow requires a host that implements `Node_execute`, the declared result operations and any requested continuations. Confirm the target host's advertised capabilities before using this flow.

1. In FFmpeg++, enable Settings → Experimental features → Plugins.
2. Open Plugins from the desktop sidebar or mobile bottom navigation, and import dist/audio-gain.fppplugin.
3. Read the summary, the first-enable risk warning and, where applicable, the preview stability warning, then enable the plugin. The example requests no file/network permissions.
4. Open the node editor, add Audio Gain, and connect an audio Start → Audio Gain → Output. Set Gain (dB) to -6, select an output file, and run through the normal task queue.
5. The WASM result is {"operation":"audio.volume","decibels":-6}; the host validates it and translates it to the existing audio processing mechanism. The plugin never receives a source/output path or arbitrary FFmpeg/shell access.

IsLogic=true permits the existing enable/status control connection; it does not turn this media node into a logic gate. v1 media nodes have one data input and one data output. Missing/disabled plugins retain graph data but cannot execute.

## Theme and AI data example

~~~sh
python3 tools/build_plugin.py --example examples/theme-ai --output dist/theme-ai.fppplugin
~~~

This data-only package has no module, needs no compiler, and requests no I/O permissions. Its theme declares host-whitelisted appearance values (including the existing liquid-glass style). Its AI catalog contains an explicitly fictitious api.example.org provider/model, for importing and editing a configuration only; replace the endpoint/model before use and enter credentials in the normal AI settings. Imported profiles are disabled initially. Applying a theme or importing AI data is an explicit preview/confirmation action; installing a package does not silently apply either contribution.

## 中文：语言、图标与技能数据包

数据包可省略 module 和 Node_info，无需 clang、Node.js 或 WASM 后端在线；format_version 和 api_version 保持 1。各贡献列表至多 64 个对象，新增字段必须在 required_capabilities 声明对应能力：languages → plugin_languages.v1，language_packs → language_packs.v1，icon_packs → icon_packs.v1，skill_packs → agent_skills.v1。旧清单保持有效，按目标宿主实际支持的能力选择扩展。

在 SDK 根目录执行（Windows 可改用本地 dist 输出路径）：

~~~sh
python3 tools/build_plugin.py --example examples/language-ja --output /tmp/language-ja.fppplugin
python3 tools/build_plugin.py --example examples/language-zh-hant --output /tmp/language-zh-hant.fppplugin
python3 tools/build_plugin.py --example examples/agent-skills --output /tmp/agent-skills.fppplugin
python3 examples/icon-pack/make_icons.py
python3 tools/build_plugin.py --example examples/icon-pack --output /tmp/icon-pack.fppplugin
~~~

- **语言：** [日语清单](examples/language-ja/manifest.json)和[繁体中文清单](examples/language-zh-hant/manifest.json)提供部分翻译。languages 最多 32 个 locale，按宿主 normalizePluginLocale 归一化（如 ZH_hAnt_tw → zh-Hant-TW），规范化后重复拒绝。语言 envelope 见[语言 Schema](schema/language.schema.json)：kind 为 ffmpegpp.language，name 1–120 字符，fallback 只接受 en/zh，direction 为 ltr/rtl。strings 1–4096 项，key 匹配 ^[A-Za-z][A-Za-z0-9_]{0,127}$，文本可为空、至多 8192 个 UTF-16 code unit、无 NUL；紧凑 UTF-8 strings JSON 合计至多 192 KiB。空译文会显示为空，省略 key 才会 fallback。
- **字符串参考：** [key 清单](reference/language-strings.json)来自宿主 AppStrings String getter；另有 aiModelCount/aiSearchResultsCount 使用 {n}，aiSearchingHint/aiNoSearchResultsHint 使用 {q}。插件启用后语言自动进入设置，缺译使用内置 fallback，禁用后恢复内置语言。同一 locale 按 pluginId 排序首个包优先。AppStrings 之外仍有硬编码 UI，不承诺全界面覆盖。
- **图标：** [图标 Schema](schema/icon-pack.schema.json)和[示例清单](examples/icon-pack/manifest.json)支持 string 或最多 32 项 locale map 名称；每名称 1–120 字符、无控制符。pack id 匹配 ^[a-z][a-z0-9_-]*$、最多 64 字符；icons 1–128 项，key 为不带 .svg 的 TablerGlyph 文件名、最多 64 字符。仅静态 PNG/JPEG/WebP，每图 512 KiB、每边至多 1024 像素、每包按条目累计 4 MiB。未替换 glyph 使用内置图标。先运行[标准库小图生成脚本](examples/icon-pack/make_icons.py)，再构建；builder 自动收集所有引用图片和主题 wallpaper，拒绝缺失、穿越、符号链接、大小写冲突与超预算资源。
- **技能：** [技能 Schema](schema/agent-skills.schema.json)和[示例](examples/agent-skills/manifest.json)使用 ffmpegpp.agent-skills、schema_version=1、id/name/skills。每包 1–32 条，各项 id/name/instructions 必需、description 可选；id 最多 128 UTF-8 字节且匹配 ^[a-zA-Z0-9][a-zA-Z0-9._:-]*$；name 最多 256 UTF-8 字节，description 最多 4096，instructions 每条 32 KiB、合计 128 KiB，均禁 NUL。包内不允许 enabled，导入为宿主独立副本且默认禁用。启用仅附加 AI 提示词，不执行脚本或扩大工具权限；设置也支持单独 SKILL.md/ZIP 与现有 ffmpegpp.ai-config JSON 导入。
- **主题：** [主题 Schema](schema/theme.schema.json)新增 theme_preset、card_material、dark_mode、font_size、font_weight_index/font_weight、font_family、disable_animations、use_dynamic_color、nav_auto_hide 和移动导航选项，values 最多 64 项。安卓会将旧样式名转换为完整预设，并应用显式玻璃和边框参数。字体大小 12–24，字重索引整数 0–4。wallpaper 资源自动打包，但仍受单文件 8 MiB 与宿主实际解码预算限制。

Qt 桌面端统一使用莫奈配色。制作主题包可从 [Material Studio](examples/material-theme/manifest.json) 示例开始。Qt 接受 `theme_preset`（仅 `material`）、`theme_color`、`theme_color2`、`use_theme_color`、`dark_mode` 和 `canvas_bg`。桌面端还支持上文的外观字段、字体、字号、字重和动画开关。壁纸、移动玻璃预设和 AI 目录仅适用于支持它们的宿主。打包命令在 SDK 根目录运行。

~~~sh
python3 tools/build_plugin.py --example examples/material-theme --output dist/material-theme.fppplugin --self-test
~~~

先运行图标生成脚本，再执行标准库回归：

~~~sh
python3 -m unittest discover -s tests -v
~~~

完整 schema 测试需要可选 jsonschema 库，未安装时明确跳过；builder 始终只依赖标准库。data-only 的 --self-test 验证声明与资源，WASM 自测仍调用 Node.js。图片容器/尺寸检查不能替代宿主完整解码；发布前在目标宿主检查安装、设置选择、fallback、禁用与卸载。

## Safety, compatibility and upgrades

Manifests carry format_version=1, api_version=1, an application version range and semantic Basic_info.Version. Dependencies use [{"id":"org.example.base","version":">=1.0.0 <2.0.0"}]. Install and enable required compatible dependencies first. The host rejects missing, disabled, incompatible and cyclic dependencies. Installing an upgrade does not automatically authorize new code or permissions; review and enable it again. Use the manager's rollback action to restore the retained previous package when available.

Default budgets: 16 MiB memory, 1000 ms and 1000000 fuel; host ceilings: 64 MiB, 5000 ms and 10000000 fuel. No guest threads, WASI or automatic start function. File reads/writes and exact HTTPS origins must be declared and explicitly granted. File capabilities are restricted to a private plugin data directory. Optional I/O uses bounded JSON host_request/continuation messages, not additional imports. Exceptions, traps and limits surface as plugin errors; they are not a general native-process security boundary.

Package limits: ZIP 16 MiB; total expanded data 32 MiB; each file/module 8 MiB; manifest/request/response JSON 256 KiB; 256 ZIP entries. Paths must be portable ASCII relative paths. Backslashes, dot segments, drive/UNC paths, Windows device names, case-insensitive duplicates, symlinks and special files are rejected.

Host I/O limits: 128 KiB content per request before Base64 encoding, 2 MiB per whole invocation, at most 16 uniquely identified requests. Private plugin data is limited to 16 MiB and 256 files. All guest restarts and I/O share one wall-clock time_ms budget. file.read returns {content_base64,bytes}; file.write returns {bytes}; http.get returns {status,content_base64,content_type}. HTTP redirects are not followed and ambient application credentials are not sent. Permission/path errors return host_response.ok=false; timeout, budget exhaustion and cancellation terminate the whole invocation.

Treat plugin data as untrusted. Keep credentials out of packages, declare only necessary capabilities, and handle host I/O rejection. Validate the package in the actual application runtime as well as with the bundled Node validator before publishing.

## Public schemas

This Qt branch uses the SDK directly from the repository. To regenerate and verify the public schemas, run these commands from the repository root.

~~~sh
python3 plugin_sdk/tools/sync_assets.py
python3 plugin_sdk/tools/sync_assets.py --check
~~~

The synchronizer checks the SDK file list and project license and writes schemas to `docs/public/schemas/` with local references adjusted to their public filenames. The Qt checkout does not generate a mobile asset directory. Include `plugin_sdk/LICENSE` when distributing the SDK.

The original SDK sources use the source-available MIT + No Capture License (MITNC-1.1). See [LICENSE](LICENSE) for the complete terms. Independent third-party components, including artwork distributed in plugin packs, retain their own licenses.
