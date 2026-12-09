# 插件：扩展节点与应用配置

插件系统在 **6.0.0 beta 开发阶段**引入。本章按当前工作区 **6.0.0-beta3+2** 说明操作和接口；beta3 仍是开发中的版本，本地历史 beta1、beta2 标签不含插件系统。适用范围见[版本说明](../reference/versions.md)。

插件把一组扩展装成一个 .fppplugin 包。你可以安装现成包，也可以用应用导出的 SDK 制作自己的包。安装、启用和使用贡献是三个独立步骤：安装保存包；启用让已验证的贡献可用；应用主题、导入配置或运行节点才会产生具体效果。

## 目前可以扩展什么

| 扩展 | 可以做的事 | 使用位置与边界 |
| --- | --- | --- |
| Wasm 处理节点 | 增加媒体处理节点，声明参数、媒体类型、颜色、分类及附加连接限制 | 在节点编辑器添加；宿主生成表单，节点固定一个数据输入和一个数据输出 |
| 主题与壁纸 | 提供已有主题预设、材质、强调色、字体显示选项、导航选项及包内静态壁纸 | 启用后预览并确认；使用宿主已有渲染器，字体须由系统或宿主提供 |
| AI 供应商与模型目录 | 提供端点、协议、模型能力与默认参数 | 预览后导入 AI 设置；新供应商默认禁用，密钥由用户另行配置 |
| 界面语言 | 提供 AppStrings 使用的翻译、缺译回退和文字方向 | 启用后进入设置的语言选项；仍有部分界面使用内置文字 |
| 图标包 | 替换宿主使用的 TablerGlyph 图标 | 选择后生效；仅支持静态 PNG/JPEG/WebP，未覆盖图标保留内置外观 |
| Agent 技能 | 提供供 AI 使用的指令文本 | 确认导入为独立副本，再在设置中启用；不会执行附带脚本或授予工具权限 |

主题、AI、语言、图标和技能包可以只含数据，**无需 Wasm 模块或编译器**。节点插件则需要应用的原生 Wasm 运行时；媒体执行还取决于当前 FFmpeg 的编码器和滤镜。一个包也可以同时包含多种贡献。

## 第一次使用

1. 在 **设置 → 实验性功能** 打开“启用插件系统”。默认关闭；开启后主导航显示“插件”入口，位置随桌面或移动导航布局变化。
2. 打开插件页，选择“导入插件”，或进入“插件市场”获取包。
3. 核对安装预览中的身份、版本、节点和权限，确认安装。新安装保持禁用。
4. 点击“启用插件”，核对来源并确认风险提示；预览版还会提示稳定性。文件和网络权限逐项选择，未选即拒绝。
5. 根据包的内容添加节点、选择语言或图标，或单独预览并导入主题、AI 配置和技能。

完整步骤、配置与卸载结果见[安装与使用插件](./usage.md)；软件源、下载及兼容性见[插件市场](./marketplace.md)。如果插件页提示节点运行服务尚未就绪，先检查后端。纯数据包仍可使用，不必反复切换已开启的实验开关。

## 按目标阅读

- **使用现成扩展：** [安装与使用](./usage.md) → [市场与软件源](./marketplace.md) → [安全与兼容性](./security.md)。
- **开发第一个节点：** [编译并运行 Audio Gain](./getting-started.md) → [设计节点与配置](./development.md) → [完整 API](./api.md)。
- **制作数据包：** [主题、AI、语言、图标与技能教程](./contributions.md)，无需先学习 Wasm。
- **构建与维护：** [SDK 工具、测试和发布](./sdk.md)；维护宿主时再看[内部架构](./architecture.md)。

站点保留 [Audio Gain](/examples/plugin-demo.fppplugin)、[Video Flip](/examples/video-flip.fppplugin)、[Media Toolkit](/examples/media-toolkit.fppplugin) 和[主题/AI](/examples/plugin-theme-ai.fppplugin)下载。它们适合演示基础流程；需要验证当前扩展时请使用当前 SDK 重新构建，差异见[历史下载产物](./sdk.md#历史下载产物)。

## 使用前理解的边界

节点的 Wasm 代码接收参数、设置和无路径文件元信息，再返回宿主允许的操作计划。它没有通用 shell、原生 DLL/SO、Flutter Widget 注入或任意 FFmpeg 命令执行入口。可选文件权限仅用于插件私有数据目录；网络权限按精确 HTTPS origin 授权。图中的插件快照只用于保存显示与参数，不能替代当前插件的启用与授权。

应用会检查包格式、接口、资源预算及执行结果；这些检查不等于代码审计。停用或卸载后，已有图节点及参数仍保留，但不能执行。已明确导入的 AI 配置、技能副本，以及已确认应用的主题和壁纸，由宿主管理，生命周期见[使用指南](./usage.md#禁用、卸载、升级与回滚)。

源码依据：[插件页面](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/plugins_page.dart)、[插件管理器](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manager.dart)、[清单与能力](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/plugins/plugin_manifest.dart)。
