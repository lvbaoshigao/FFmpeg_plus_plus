# 版本与迁移

本手册于 **2026-12-09** 按当前工作区核对：提交 `d3da05c` 与已有的未提交实现，应用版本为 **`6.0.0-beta3+2`**。软件版本、FPPX 文件版本和插件 API 版本是分别管理的标识。安装包实际具有哪些功能，以对应发布内容和运行时能力为准。

## 先区分这些版本号

| 标识 | 当前含义 | 不能据此推断什么 |
| --- | --- | --- |
| `6.0.0-beta3+2` | Flutter 应用版本与构建号 | 不证明该工作区已经上传为 Release |
| `6.0.0-beta3` | 后端、插件宿主和更新比较使用的软件文本版本 | 不等于插件 ABI 或文件格式版本 |
| FPPX legacy / V2 / V3 | 流程文件的外层容器格式 | 不能从 `.fppx` 扩展名判断是哪一代 |
| `document_schema_version` | V3 manifest 中的文档结构版本，目前为 1 | 不会把容器切换到其他版本 |
| 插件 `format_version` / `api_version` | 插件包清单格式、WASM ABI 约定 | 不等于插件自己的 `version` |
| 插件 `app_version` | 插件声明的应用兼容范围 | 不能代替宿主能力发现和用户授权 |

## 6.0.0 beta 与插件引入

**插件系统在 6.0.0 beta 开发阶段引入**，后续增加插件市场与更多扩展类型。为了使用完整教程，请选择包含相关实现的后续构建。

| 本地已核对的版本或提交 | 范围 |
| --- | --- |
| [`6.0.0-beta1`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/6.0.0-beta1)，2026-11-15 | 较早 beta 标签，不含后续插件系统 |
| [`6.0.0-beta2`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/6.0.0-beta2)，2026-11-20 | 仍早于插件系统引入，不能按新版插件教程直接使用 |
| [`db52359`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/db52359)，2026-11-27 | 引入插件系统、受限 WASM 运行时和 SDK |
| [`4385928`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/4385928)，2026-12-03 | 当前 V3 实现所在的格式更新 |
| [`22f0753`](https://github.com/lvbaoshigao/FFmpeg_plus_plus/commit/22f0753)，2026-12-08 | 增加插件市场等功能 |
| 当前工作区 | 包括现有未提交的语言、图标、Agent 技能等扩展，按当前代码说明 |

提交日期不是安装包上传日期。本次不推测远端新增标签或安装包发布状态，实际下载请查看[Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases)。

## 旧节点文件如何迁移

### legacy：兼容读取，转换后编辑

早期 FPPX 节点格式已经由新版取代。当前 GUI 能识别并只读预览旧图，**不再直接编辑 legacy 格式**。在配置库选择旧条目后，确认转换为新版副本，保存成功后再编辑。

转换时的“保留原文件”选项管理的是配置库中的旧条目；不保留时，删除的是旧库条目，不会改写或删除你在磁盘上的原始 FPPX。项目页直接应用旧图，也需要确认转换为新版后应用。

没有节点图的传统配置不能仅靠改扩展名变成可运行流程。传统表单编辑模式与画布的“传统布局”也不同：前者已经移除，后者仍是外观选项。

### V2：继续读取，导出升级到 V3

普通 V2 节点文件仍可读取和编辑，当前 GUI 的新版导出写出 V3。建议保留原 V2 文件，输出一个新的 V3 文件。V2 早先没有完整保存的连接 ID 或未知字段，不会在转换后自动恢复。

含无法安全保留来源扩展的 V2 文件会受到只读和导入保护限制；不能根据诊断结果拼一个新文件来冒充原件。

### V3：当前的新版格式

V3 用明确的容器版本和 CBOR 模块保存完整节点文档。当前版本可以保存空图、未完成图或未知节点等文档内容，但**能保存不等于能执行**，入队运行仍检查节点、连接、媒体与插件能力。

V3 的未知可选格式信息可能使文档只读；未知必需能力会拒绝导入。“强制导入”不会补齐这些能力，也不能绕过文件认证或必需能力检查。详细结构与限制见[格式与兼容性](../node-files/formats.md)。

## 快捷配置和插件也要分别检查

- **快捷配置 JSON** 是独立的编辑与交换格式，仍可导入、编辑和应用。裸节点图 JSON 不走这个入口，具体写法见[节点文件教程](../node-files/first-file.md)。
- **含插件的节点图** 保存插件身份、节点声明快照和参数，不会安装插件。接收方需要安装、启用兼容插件；执行以本机实时声明为准。
- **插件兼容范围** 之外，还要检查 `required_capabilities` 和宿主实际能力。清单写着 `>=6.0.0-beta2`，不表示 beta2 标签实际具有插件系统。
- **加密文件** 要核对接收端格式。当前 V3 加密包含介绍、manifest 和文档；历史 V2 只加密数据区。

## 迁移前后检查清单

1. 保留原始配置、JSON 源稿和外部媒体资源。
2. 在当前版本读取配置，先看错误、警告与只读提示。
3. 需要时转换为新版副本，再在画布中检查节点、连线、逻辑块和插件引用。
4. 导出新 V3 文件，重新导入核对结构与参数。
5. 给一份短素材应用配置并执行，检查真实成品，再扩大到批量处理。

FPPX 不自动包含媒体、字幕、字体、水印或插件程序。迁移和交换时需要另行准备这些依赖。

## 核对依据

- [应用版本与最低 SDK](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/pubspec.yaml)、[发布工作流](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/.github/workflows/build-release.yml)。
- [统一文件导入导出](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/services/fppx2_service.dart)、[配置库转换](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/config_library_page.dart)。
- [原始 V3 规范](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/server_cpp/docs/fppx-v3-format.md)、[插件兼容性](../plugins/security.md)。
