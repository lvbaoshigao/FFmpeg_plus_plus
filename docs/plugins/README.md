# 插件文档兼容入口

请从[插件系统索引](./index.md)进入站点文档。本目录存放使用说明、开发流程和 API 参考；可导出的 SDK 位于仓库的 `plugin_sdk/`，在应用插件页的新增入口导出后使用。导出包包含头文件、Schema、源码示例和构建工具，不包含编译器、Flutter 或 FFmpeg。

本文档描述[当前开发工作区](../reference/versions.md)，不代表已发布的 6.0.0-beta2 已包含插件系统。清单中的 `app_version` 是兼容范围声明；需要新增扩展的包还应声明对应的 `required_capabilities`。

- [编译并运行第一个插件](./getting-started.md)：工具链、导入和运行。
- [插件开发流程](./development.md)：设计、实现和验证顺序。
- [插件清单与 API](./api.md)：对外字段、能力和 WASM ABI 的统一参考。
- [SDK 构建、测试与发布](./sdk.md)：命令工作目录、fixture、资产镜像与历史下载包边界。
- [主题与 AI 配置](./contributions.md)：数据贡献的开发与应用流程。
- [安全、兼容性与升级](./security.md)：权限、资源预算与生命周期。
- [内部架构](./architecture.md)：宿主实现分工和数据流。
