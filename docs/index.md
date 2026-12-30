---
layout: home
hero:
  name: FFmpeg++
  text: 从一次处理，到可复用的媒体工作流
  tagline: Qt 桌面版的安装、搜索命令、快速模式和任务队列指南，并保留 Flutter 历史教程供迁移时查阅。
  actions:
    - theme: brand
      text: 开始之前
      link: /guide/introduction
    - theme: alt
      text: 使用快速模式
      link: /features/quick-config
    - theme: alt
      text: 学习节点编辑器
      link: /nodes/
features:
  - title: 第一次使用
    details: 下载、检查 FFmpeg 环境、导入素材、配置并执行第一个任务。
    link: /guide/installation
  - title: 节点与逻辑控制
    details: 逐类认识媒体处理节点、端口与连线，学习逻辑门、计时器和循环块。
    link: /nodes/
  - title: 文件与扩展开发
    details: 了解流程文件、插件声明与宿主接口，按分支核对可执行能力。
    link: /node-files/
---

## 这份手册能帮你完成什么

FFmpeg++ 将视频、音频和图片的处理步骤组织为可视化流程。你可以先用列表式的快速模式压缩或转码一个文件，再用节点编辑器组合复杂步骤、保存模板并批量复用。插件还能补充处理节点和外观、语言等扩展。

本手册按从使用到开发的顺序编排。Qt 桌面版请优先阅读入门、搜索、快速模式、队列、设置和构建章节。节点格式与部分插件开发教程保留了 Flutter 实现说明，使用前请核对页面的分支范围。

| 章节 | 阅读后可以完成什么 |
| --- | --- |
| [1 开始之前](./guide/introduction.md) | 了解用途，选对安装包，认识界面，完成一次视频截取 |
| [2 快速模式](./features/quick-config.md) | 添加有序处理步骤，配置参数，保存、入队并检查结果 |
| [3 节点编辑器](./nodes/index.md) | 创建与连接节点，查阅视频、音频、图片及逻辑节点，编排复杂流程 |
| [4 编写节点文件](./node-files/index.md) | 理解旧格式迁移，编写节点与连线数据，制作和验证新版 V3 文件 |
| [5 插件](./plugins/index.md) | 本地安装扩展，配置权限和使用方式，从插件市场管理软件源 |
| [6 编写插件](./plugins/development.md) | 从 SDK 示例做出插件，编写清单和界面，使用[完整插件接口](./plugins/api.md) |
| [7 编译](./build/index.md) | 克隆源码，准备工具链，在 Windows、Linux、macOS 或 Android 本地构建 |
| [8 术语表](./reference/glossary.md) | 用日常说法理解编码、逻辑控制、文件格式与插件接口 |

## 按眼前的任务直接查阅

- 想用命令打开页面、定位插件或搜索设置，可查看[搜索、命令与补全](./guide/search.md)。
- 想尽快压缩一个视频，可查看[快速模式](./features/quick-config.md)。
- 想了解节点用途，可查看[视频](./nodes/video.md)、[音频](./nodes/audio.md)、[图片与通用](./nodes/image-common.md)节点，并核对当前分支的执行支持。
- 收到旧配置或希望手写流程，可查看[节点文件](./node-files/index.md)与[版本迁移](./reference/versions.md)。
- 想扩展软件，可先查看[插件](./plugins/index.md)的能力范围，再查[宿主接口](./plugins/api.md)。
- 任务失败或找不到结果，可查看[队列](./features/queue.md)、[日志](./features/logs.md)与[常见问题](./reference/faq.md)。

## 手册适用版本

Qt 桌面指南按 **2026-12-30 的 `qt-ui-port` 工作区**核对。`main` 保留 Flutter 历史实现，Android 后续迁移位于 `mobile_UI`。本分支的构建版本、节点存储与插件执行能力分别以对应页面为准，不能用上游 Flutter 发行版本推断 Qt 功能。完整边界见[版本与迁移](./reference/versions.md)。

操作步骤采用中文界面名称。桌面端与 Android 的入口不同之处在相关页面分别说明。下载、保存、图校验和真实任务执行是不同阶段，教程会说明每一步应检查的结果。

需要维护手册或了解宿主实现时，另见[文档本地预览](./deployment/local.md)、[开发架构](./development/index.md)及[原生 FFI 协议](./development/backend-api.md)。
