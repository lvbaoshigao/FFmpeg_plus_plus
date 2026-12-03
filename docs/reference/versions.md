# 版本边界与迁移

本页的历史标签边界于 **2026-11-30** 核对，基线是提交 `1056e5139721fafb6e16cac41057216d330d828a` 加当时已有的未提交实现；应用、后端和发布工作流当时仍沿用 beta2 字符串。**历史版本字段不能证明工作区所有功能已包含在 beta2 安装包中。**

## 本轮版本声明（2026-12-03）

当前开发工作区已将应用声明从 `6.0.0-beta2+1` 更新为 **`6.0.0-beta3+2`**。原生后端、更新比较、插件宿主、MCP 服务诊断以及发布工作流的当前软件文本版本统一为 `6.0.0-beta3`；这是本轮开发版本声明，不代表已经创建标签、上传安装包或完成所有目标平台验收。

本轮沿用已有 `beta1 → beta2` 的 `betaN` 拼写，递增为 `beta3`，Flutter 构建号从 1 加到 2。仓库原先没有明文的递增算法；这是基于现有序列与本轮授权确定的版本，不把 SemVer 本身误写为强制规定了 `betaN` 或构建号递增方式。`+2` 用于构建标识，不参与 SemVer 的版本优先级比较。

| 标识 | 本轮取值与用途 |
| --- | --- |
| 应用版本与构建号 | `6.0.0-beta3+2`，用于 Flutter 包和崩溃报告；Android `versionName`、`versionCode` 从 Flutter 派生 |
| 当前软件文本版本 | `6.0.0-beta3`，用于后端 ready 消息、更新判断、插件宿主/MCP 服务诊断与打包标签 |
| FPPX 容器版本 | V3 单独使用显式版本字段；V2 仍按其旧文件头读取，不能从软件版本推算格式版本 |
| MCP/插件协议与 SDK API | 本轮不因应用版本递增而更改；最低应用版本约束和历史样例保留其原有含义 |

当前开发代码新增 FPPX V3：完整图和快速参数采用 CBOR 类型化二进制编码，新版导出显式选择 V3，legacy/V2 读取保留。未知可选格式信息触发只读，需要保留原文件；未知必需能力拒绝导入。完成范围及最终回归记录见 [V3 规范](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/docs/fppx-v3-format.md) 与 [审计状态记录](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/docs/fppx-next-format-audit-plan.md)。

## 标签版与开发工作区

| 范围 | 代码快照 | 使用本手册时的边界 |
| --- | --- | --- |
| `6.0.0-beta1` | [`7d108df`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/6.0.0-beta1)，标签提交日期 2026-11-15 | 当时已有节点图、AI 多轮工具及 MCP；不包含后续实验插件 |
| `6.0.0-beta2` | [`c85ec4e`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/6.0.0-beta2)，标签提交日期 2026-11-20 | 含本节列出的六个新增媒体节点；不含 11 月 27 日后的插件系统及旧配置只读迁移行为 |
| 当前已提交主线 | [`1056e513`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/1056e5139721fafb6e16cac41057216d330d828a)，2026-11-29 | 包含 beta2 标签之后的插件、旧配置只读转换、更新源等改动；现有标签未覆盖这些后续提交 |
| 当前未提交工作区 | 审查时本地代码与既有改动 | 包含体积压缩、AI 批量图编辑、插件增量能力及资源防护等；首个发布版本待核实 |

标签提交日期不是安装包上传时间。各平台实际产物、签名及 GitHub Release 状态以[对应发布页](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases)为准；本轮未核实远端全部附件，不从 beta 名称推断 GitHub 的 Pre-release 标志。

## 已核实的功能生命周期

下表区分变更提交与已核实包含它的标签；“已包含”不等于证明所有更早版本均不支持。仓库存在等价历史重写，因此同时检查标签树和变更内容，不能只按提交标题或版本号字符串排序。

| 功能 | 已核实的历史边界 | 对当前使用的影响 |
| --- | --- | --- |
| Flutter 界面与后端演进 | `1.0.0` 已为 Flutter/Dart + Python；[`2.0.0`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/2.0.0/server_cpp) 引入 C++17 后端；[`3.2.0`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/3.2.0/ffmpegpp_gui/lib/services) 已有 FFI 共享库及节点图 | 旧 Python/stdin 服务的部署方式不能直接用于当前共享库架构 |
| 传统表单编辑模式 | [`c89cc70`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/c89cc70) 标记“即将弃用”，`v5.0.0` 标签仍保留；[`ea7785a`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/ea7785a) 删除入口及表单，`5.3.6` 标签中已移除 | 使用节点编辑器或快速模式；“传统”元素布局是另一项外观设置，仍保留 |
| 旧 FPPX | [`3.2.0`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/3.2.0/ffmpegpp_gui/lib/services) 已含旧导出器，当时格式为 1.0，之后演进为 1.2 | 第五章配套 Python 工具只处理 1.2 节点模式，不能称为全历史格式解码器 |
| 新版模块化 FPPX | [`ea7785a`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/ea7785a) 及等价变更引入，`5.3.6` 标签已包含 | 新版不是 6.x 首次引入；按文件头和节点注册表判断兼容 |
| 新版 FPPX 口令加密 | [`f1eacd6`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/f1eacd6)，`5.30.51` 标签已包含 | 当前为 AES-CBC + HMAC-SHA256；旧 FPPX 封装没有加密开关 |
| MCP | [`72ec50d`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/72ec50d) 及等价变更，`4.7.2` 标签已包含 | 早期监听与鉴权不同，当前配置不能整体追溯到最早版本；使用[当前接入说明](../features/mcp.md) |
| AI 多轮工具调用 | [`88a5b83`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/88a5b83)，beta1/beta2 标签已含工具结果续接 | 当前工作区进一步完善用户回答等待、预算与调用上限；批量 `edit_graph` 尚未提交 |
| 六个媒体节点 | [`2e01d13`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/2e01d13)，进入 `6.0.0-beta2` | 频谱图、波形图、音频倒放、视频倒放、音频均衡器、视频淡入淡出及节点排序属于该标签内容 |
| 实验插件/WASM/SDK | [`cab566c`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/cab566c)、[`424e934`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/424e934)，2026-11-27，现有标签未包含 | beta2 标签没有插件系统；需要包含该实现的后续构建与有能力的后端 |
| 旧配置只读与新版副本 | [`33ba883`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/33ba883)，2026-11-29，现有标签未包含 | 当前 GUI 先只读预览旧图，转换为新版副本后编辑；节点编辑器导出新版，配置库旧条目仍按旧格式导出；底层旧导入/导出接口保留 |
| 体积压缩及插件增量 | 当前未提交：`mediaCompress`、`edit_graph`、六项插件扩展能力、Linux 音频后端及资源预算加强 | 尚无可靠发布版本；不能写成“自 beta2 引入”，按当前构建、能力发现和对应参考页检查 |

## 迁移已有配置

1. 保留旧文件和自有 JSON 源文件。当前 GUI 读取旧版节点配置后先只读查看，确认转换得到新版副本，再编辑或应用；不会自动更新原始外部文件。
2. 没有可用节点图的传统配置与“旧 FPPX 节点图”分别处理。传统表单入口被移除，不表示所有旧 FPPX 都不能读取；快捷配置 JSON 仍有自己的导入、编辑和加密路径。
3. 新版配置不能假定旧软件能读，尤其 V3 需要相应读取器。保留 legacy/V2 原文件，导出新的 V3 副本；V2 曾经丢失的连接 ID/未知字段不能通过升级恢复。含未保留来源扩展的 V2 以及未知可选格式信息的 V3 均只读，不能从诊断元数据重建完整文件。强制导入不增加执行能力或绕过必需能力检查。
4. 插件清单中的 `app_version: ">=6.0.0-beta2 <7.0.0"` 只是运行时的比较器约束，不是 beta2 已支持插件的发布证据。新增扩展还须检查 `required_capabilities` 和实际 `host.capabilities`，不能只比较应用版本号。
5. 配置交换不包含媒体、字幕、字体、水印或插件程序。接收方须准备资源、安装兼容插件，并先运行短素材验证。

详细步骤见[配置库](../features/library.md)、[文件格式](../node-files/formats.md)及[插件兼容性](../plugins/security.md)。

## 待核实信息

- 当前工作区新增能力和 beta2 之后提交首次进入哪个正式发布：缺少覆盖这些改动的新标签与对应发行说明。
- 每个内置节点、设置和平台服务的最初引入版本：本表只为已核实项目给出边界，其他页面的“当前”不表示自 beta2 起始。
- 各历史标签的实际安装包内容、签名、上传日期和全平台运行结果：工作流矩阵只证明配置了构建目标，不能代替附件与实机记录。

本页是核实过的兼容性摘要，不替代完整发布日志。新增版本时应同步核对 [pubspec](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/pubspec.yaml)、[原生版本](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/src/dll_main.cpp)、[发布工作流](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)、标签树与发行记录；没有证据时保留“待核实”。
