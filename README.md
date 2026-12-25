# FFmpeg++

<div align="center">

**用快速模式和节点工作流处理视频、音频与图片**

[![Platform](https://img.shields.io/badge/platform-Windows%20%7C%20Linux%20%7C%20macOS%20%7C%20Android-blue?logo=flutter)](https://flutter.dev)
[![Flutter](https://img.shields.io/badge/Flutter-3.47%2B-02569B?logo=flutter)](https://flutter.dev)
[![C++](https://img.shields.io/badge/C%2B%2B-17-00599C?logo=cplusplus)](https://isocpp.org)
[![License](https://img.shields.io/badge/license-MITNC--1.1-custom)](LICENSE)

简体中文 | [English](README_EN.md)

[下载软件](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) · [中文手册](docs/index.md) · [快速模式](docs/features/quick-config.md) · [节点编辑器](docs/nodes/index.md) · [插件开发](docs/plugins/development.md)

</div>

FFmpeg++ 把媒体处理步骤组织成可编辑、可复用的流程。你可以用它压缩体积、转换格式、截取片段、提取音频、烧录字幕、调整画面与声音，也可以保存一套处理方法，再应用给一批素材。

界面使用 Flutter，C++17 原生后端通过 Dart FFI 连接；FFmpeg 执行媒体处理，ffprobe 读取时长、编码和轨道等信息。当前面向 Windows、Linux、macOS 和 Android。

> 本手册按当前 `6.0.0-beta3` 工作区编写。最新版流程文件为 FPPX V3，兼容读取 legacy / V2；插件系统在 6.0.0 beta 开发阶段引入。已下载安装包的实际能力请核对[版本与迁移](docs/reference/versions.md)。

## 开始之前

从 [Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) 的 Assets 选择对应系统和架构的安装包：

| 平台 | 安装包目标 |
| --- | --- |
| Windows x64 | `FFmpeg++_v*_setup.exe` |
| Linux x64 / ARM64 | `ffmpegpp_*_amd64.deb` / `ffmpegpp_*_arm64.deb` |
| macOS Intel + Apple Silicon | `FFmpeg++_v*_macOS.dmg` |
| Android arm64，Android 8.0+ | `app-release.apk` |

实际附件以该次发布为准。桌面端需要可用的 FFmpeg 与 ffprobe；缺少时可从设置里的 FFmpeg 安装助手处理。Windows 提供 Winget 和 ZIP 导入，Linux 使用 apt / dnf / pacman，macOS 使用 Homebrew。Android 随 APK 打包相关工具。完整步骤见[下载与首次启动](docs/guide/installation.md)。

一次处理的基本顺序是：

```text
添加素材 → 等待解析 → 配置并保存 → 加入队列 → 开始处理 → 打开成品检查
```

保存配置和加入队列都不会立即启动转码。第一次可以跟着[截取视频第 2～8 秒](docs/guide/first-task.md)完成练习。

## 快速模式

快速模式使用两步向导：先选处理节点并排好顺序，再逐项配置参数。适合一个文件顺序完成几项操作，也支持重复添加同类节点。

例如视频压缩只需添加“体积压缩”、选择程度、保存并入队；提取声音后降低音量，则使用“提取音频 → 调整音量”。想边做边学，阅读[快速模式教程](docs/features/quick-config.md)。

## 节点编辑器

在画布上创建并连接“源文件 → 处理节点 → 输出”。节点的连线决定处理顺序，属性面板负责参数。可以配置分支、多个输出、逻辑控制和循环，并将流程留在配置库中复用。

<p align="center">
  <img src="make/2.png" alt="FFmpeg++ 节点编辑器" width="85%">
</p>

| 类别 | 能完成的处理 | 教程 |
| --- | --- | --- |
| 视频 | 转码、字幕、时间截取、帧提取、滤镜、变换、叠加、帧率、倒放、淡入淡出等 | [视频节点](docs/nodes/video.md) |
| 音频 | 格式、音质、速度、音量、动态压缩、元信息、提取、响度、降噪、均衡器、波形与频谱图等 | [音频节点](docs/nodes/audio.md) |
| 图片与通用 | 格式转换、缩放、裁剪、旋转、亮度、颜色、锐化、降噪、通道和体积压缩等 | [图片与通用节点](docs/nodes/image-common.md) |
| 组合 | 多文件容器、合并媒体、图片合成视频 | [容器与组合](docs/nodes/containers.md) |
| 逻辑控制 | 与、或、非等逻辑门、固定信号、计时器、使能与状态端、重复和选择循环 | [逻辑节点](docs/nodes/logic.md) |

从[编辑器入门](docs/nodes/index.md)学习创建、连线、预览、保存和运行；需要按类型查找全部实现时，查看[节点速查](docs/nodes/catalog.md)。

## 编写节点文件

FPPX 保存流程，便于交换和复用。当前 GUI 的新版导出为 **V3**，用明确的版本头、manifest 和 CBOR 模块保存完整节点文档。旧 legacy 格式已经由新版取代，软件支持读取与转换，但不再直接编辑旧格式；普通 V2 仍可读取，导出可升级 V3。

教程包括图形界面编写、节点与连线字段规范、逻辑块、手写数据封装、格式校验与旧文件迁移。裸 JSON 不能只改后缀就当成 FPPX。完整内容见[编写节点文件](docs/node-files/index.md)。配置文件也不自动包含媒体、字体、字幕或插件程序。

## 插件与插件市场

**插件系统在 6.0.0 beta 开发阶段引入，目前仍属实验性功能。** 插件可以增加受限 WASM 处理节点，也可以提供主题、壁纸、AI 配置、语言、图标或 Agent 技能等数据扩展，具体由当前宿主能力决定。

普通用户可导入本地插件包，检查权限并启用，再到节点编辑器或相关设置中使用。插件市场提供软件源、插件目录、下载和安装入口。使用方法见[本地安装与管理](docs/plugins/usage.md)和[插件市场](docs/plugins/marketplace.md)。

开发者可从[编译第一个插件](docs/plugins/getting-started.md)开始，学习清单、参数表单、处理实现和打包。单独的[软件提供的插件接口全集](docs/plugins/api.md)说明 WASM 入口、宿主调用、操作协议、权限、贡献类型和能力协商；[SDK 文档](docs/plugins/sdk.md)说明构建、验证和发布。

## 其他功能

- [配置库](docs/features/library.md)：保存和交换可复用模板。
- [AI 助手](docs/features/ai.md)：通过已配置的模型理解需求、查询或编辑节点图；需设置模型服务。
- [MCP 服务](docs/features/mcp.md)：为兼容的外部客户端提供工具和资源，默认关闭。
- [队列与日志](docs/features/queue.md)：检查任务状态、实际命令、错误和输出。
- [界面与设置](docs/guide/interface.md)：桌面与触屏布局、外观、快捷键和处理偏好。

## 从源码编译

```sh
git clone https://github.com/lvbaoshigao/FFmpeg_plus_plus.git
cd FFmpeg_plus_plus
```

然后按[编译总览](docs/build/index.md)准备工具链，选择 [Windows](docs/build/windows.md)、[Linux](docs/build/linux.md)、[macOS](docs/build/macos.md)或 [Android](docs/build/android.md)步骤。项目最低声明 Flutter 3.47、Dart 3.13，发布工作流当前锁定 Flutter 3.50.0；只运行 Flutter 不足以替代原生后端和媒体工具的准备。

| 目录 | 负责内容 |
| --- | --- |
| [ffmpegpp_gui](ffmpegpp_gui/README.md) | Flutter 页面、状态、图编辑、插件管理、AI 与 MCP |
| [server_cpp](server_cpp/CMakeLists.txt) | C++ 后端、媒体调用、FPPX 编解码和插件运行时 |
| [plugin_sdk](plugin_sdk/README.md) | 插件头文件、Schema、示例和构建工具 |
| [build](build/README.md) | 本地与 CI 构建脚本 |
| [docs](docs/index.md) | 中文介绍、教程与参考手册 |

只维护文档时不需要构建 Flutter 或 C++：

```sh
npm --prefix docs ci
npm --prefix docs run docs:dev
```

文档构建与验证见[文档维护](docs/deployment/local.md)。

## 完整阅读目录

[开始之前](docs/guide/introduction.md) → [快速模式](docs/features/quick-config.md) → [节点编辑器](docs/nodes/index.md) → [编写节点文件](docs/node-files/index.md) → [插件](docs/plugins/index.md) → [编写插件](docs/plugins/development.md) → [源码编译](docs/build/index.md) → [术语表](docs/reference/glossary.md)。

## 星标历史

<a href="https://star-history.com/#lvbaoshigao/FFmpeg_plus_plus&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=lvbaoshigao/FFmpeg_plus_plus&type=Date" />
  </picture>
</a>

本项目大部分代码通过 AI 协作编写，项目方向、设计取舍与验收由人工负责。

## 许可证

项目原创部分及插件 SDK 采用 [MIT + No Capture 1.1](LICENSE)（`LicenseRef-MITNC-1.1`），属于源代码可用许可。第 2 节规定了适用对象、使用限制和例外。

[Tabler 图标和逻辑门图形](ffmpegpp_gui/assets/tabler_icons/VENDOR.md)保留上游 [MIT 许可](ffmpegpp_gui/assets/tabler_icons/LICENSE)。独立第三方资源和依赖按各自许可证分发，适用范围及署名见[第三方声明](THIRD_PARTY_NOTICES.md)。
