# 插件文档入口

从[插件系统介绍](./index.md)进入中文手册。插件系统在 6.0.0 beta 开发阶段引入；本目录对应当前工作区 **6.0.0-beta3+2**，不是历史 beta1/beta2 已有功能的承诺。

- [安装、配置与使用](./usage.md)：本地包、权限、节点与数据贡献、禁用卸载和升级。
- [插件市场与软件源](./marketplace.md)：浏览、私有源、下载来源、兼容与限制。
- [编译并运行第一个插件](./getting-started.md)：导出 SDK、准备工具链、Audio Gain 和实际媒体。
- [逐步开发教程](./development.md)：最小源码节点、清单、参数、布局、设置与调试。
- [完整宿主 API](./api.md)：Wasm ABI、宿主 I/O、全部媒体 operation、数据贡献及内部 action 边界。
- [数据包教程](./contributions.md)：主题、AI、语言、图标与 Agent 技能。
- [SDK 工具与发布](./sdk.md)：命令、fixture、资源、导出与验证。
- [安全与兼容性](./security.md)：真实权限、资源预算、依赖、升级和持久化。
- [内部架构](./architecture.md)：维护者代码分工与数据流。

可导出 SDK 的源位于仓库 [plugin_sdk](https://github.com/lvbaoshigao/FFmpeg_plus_plus/tree/main/plugin_sdk)。应用插件页点击“新建插件 · 导出 SDK”，得到头文件、Schema、示例和工具，工具链由开发者另行准备。
