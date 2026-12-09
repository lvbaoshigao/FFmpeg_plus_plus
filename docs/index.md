---
layout: home
hero:
  name: FFmpeg++
  text: 从一次处理，到可复用的媒体工作流
  tagline: 视频、音频和图片的中文介绍与教程。先用快速模式完成任务，再学习节点、流程文件和插件开发。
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
    details: 编写 FPPX V3 流程文件，制作插件，查阅宿主提供的完整插件接口。
    link: /node-files/
---

## 这份手册能帮你完成什么

FFmpeg++ 将视频、音频和图片的处理步骤组织为可视化流程。你可以先用列表式的快速模式压缩或转码一个文件，再用节点编辑器组合复杂步骤、保存模板并批量复用。插件还能补充处理节点和外观、语言等扩展。

本手册按从使用到开发的顺序编排：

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

- 想尽快压缩一个视频：看[快速模式的两个练习](./features/quick-config.md)。
- 不知道某个积木有什么用：看[视频](./nodes/video.md)、[音频](./nodes/audio.md)、[图片与通用](./nodes/image-common.md)节点。
- 想让某一步有条件地执行，或重复一段流程：看[逻辑节点](./nodes/logic.md)。
- 收到旧配置或希望手写流程：看[节点文件](./node-files/index.md)与[版本迁移](./reference/versions.md)。
- 想加一个处理功能：从[第一个插件](./plugins/getting-started.md)开始，再查[宿主接口](./plugins/api.md)。
- 任务失败或找不到结果：看[队列](./features/queue.md)、[日志](./features/logs.md)与[常见问题](./reference/faq.md)。

## 手册适用版本

本次按 **2026-12-09 当前工作区**核对，应用版本为 **`6.0.0-beta3+2`**。最新节点交换格式是 **FPPX V3**，同时保留 legacy / V2 的兼容读取。插件在 **6.0.0 beta 开发阶段**引入，较早 beta 标签与当前开发构建的功能有差异。完整边界见[版本与迁移](./reference/versions.md)。

操作步骤采用中文界面名称。桌面端与 Android 的入口不同之处在相关页面分别说明。下载、保存、图校验和真实任务执行是不同阶段，教程会说明每一步应检查的结果。

需要维护手册或了解宿主实现时，另见[文档本地预览](./deployment/local.md)、[开发架构](./development/index.md)及[原生 FFI 协议](./development/backend-api.md)。
