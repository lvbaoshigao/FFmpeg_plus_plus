# 插件文档入口

本分支的用户入口是 [Qt 插件系统](./index.md)。安装、目录和生命周期见 [安装与使用](./usage.md)，请求与认证见 [插件市场](./marketplace.md)。

插件作者先查 [Qt 能力与开发](./qt-capabilities.md)，再按目标宿主阅读 [共享 API 参考](./api.md)、[开发教程](./development.md) 和 [SDK 工具](./sdk.md)。其中 Flutter `main` 的历史功能已在各页注明，不能视为 Qt 接入承诺。

Qt 目前可执行的声明式宿主操作为 `video.crop` 和 `video.flip`，可复用的属性编辑器为 `visual_crop`。通用 WASM 节点已支持元数据、编辑和保存，Qt 队列执行适配仍未实现。
