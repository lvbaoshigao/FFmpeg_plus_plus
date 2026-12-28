# FFmpeg++

<div align="center">

**面向 Android 的音频、视频与图片处理，以及可复用的可视化节点流程**

[![Platform](https://img.shields.io/badge/platform-Android%20arm64-blue?logo=android)](docs/build/android.md)
[![Kotlin](https://img.shields.io/badge/Kotlin-2.3.10-7F52FF?logo=kotlin)](https://kotlinlang.org/)
[![Jetpack Compose](https://img.shields.io/badge/Jetpack%20Compose-Material%203-4285F4?logo=jetpackcompose)](https://developer.android.com/jetpack/compose)
[![C++](https://img.shields.io/badge/C%2B%2B-17-00599C?logo=cplusplus)](https://isocpp.org)
[![FFmpeg](https://img.shields.io/badge/FFmpeg-8.0-007808?logo=ffmpeg)](https://ffmpeg.org)
[![License](https://img.shields.io/badge/license-MITNC--1.1-custom)](LICENSE)

简体中文 | [English](README_EN.md)

[下载软件](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) · [中文手册](docs/index.md) · [快速模式](docs/features/quick-config.md) · [节点编辑器](docs/nodes/index.md) · [插件开发](docs/plugins/development.md)

</div>

> **mobile_UI 分支说明：** 本分支是 Android/Kotlin 独立工作树，首选入口为 android/，界面使用 Jetpack Compose 和 Material 3。main 分支保留跨平台产品与桌面端文档；本分支的构建命令、产物和验收以[构建总览](docs/build/index.md)与[Android 构建](docs/build/android.md)为准。

FFmpeg++ 把媒体处理步骤组织成可编辑、可复用的流程。你可以压缩体积、转换格式、截取片段、提取音频、烧录字幕、调整画面与声音，也可以保存一套处理方法，再应用给一批素材。

Android 应用由 Kotlin 2.3.10、Jetpack Compose 和 Material 3 构成；C++17 原生后端通过 JNI 连接，FFmpeg 执行媒体处理，ffprobe 读取时长、编码和轨道等信息。FFmpeg、ffprobe 与后端以 arm64 原生文件随 APK 打包，不需要另装桌面运行时。

> 本手册按 Android Gradle 配置中的 versionName=6.0.0-beta3、versionCode=3 编写。它描述源代码构建和测试入口，不代表已经生成或正式发布了 APK；发布附件和签名状态请以 [Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) 为准。

## 开始之前

从 [Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) 的 Assets 选择 Android arm64 安装包。源代码构建需要 Linux x86_64 宿主、Android SDK platform 36、NDK 28.2.13676358、JDK 17 或更高版本、CMake、Make、pkg-config 以及下载和解包工具。

| 平台 | 安装包目标 |
| --- | --- |
| Android arm64-v8a，Android 8.0+ | app-release.apk |

实际附件以该次发布为准。APK 已内置相关 FFmpeg 工具；真机处理能力、MediaCodec 编码能力和厂商通知展示仍需在目标 arm64 设备上验证。

一次处理的基本顺序是：

~~~text
添加素材 → 等待解析 → 配置并保存 → 加入队列 → 开始处理 → 打开成品检查
~~~

保存配置和加入队列都不会立即启动转码。第一次可以跟着[截取视频第 2～8 秒](docs/guide/first-task.md)完成练习。

## 快速模式

快速模式使用两步向导：先选处理节点并排好顺序，再逐项配置参数。适合一个文件顺序完成几项操作，也支持重复添加同类节点。

例如视频压缩只需添加“体积压缩”、选择程度、保存并入队；提取声音后降低音量，则使用“提取音频 → 调整音量”。想边做边学，阅读[快速模式教程](docs/features/quick-config.md)。

## 节点编辑器

在画布上创建并连接“源文件 → 处理节点 → 输出”。把尚未归组的处理节点拖到展开的逻辑块内，松手即可加入。撤销一次会同时恢复位置和分组。节点的连线决定处理顺序，属性面板负责参数。可以配置分支、多个输出、逻辑控制和循环，并将流程留在配置库中复用。导入旧版 Qt 的提取音频配置时，试听和执行使用相同的片段范围。

点工具栏的旋转图标可切换[横屏编辑](docs/settings/editor.md)和跟随系统方向。横屏空间充足时，节点列表、属性或预览会在画布旁展开，可一边调参数一边平移、缩放画布。退出编辑器后恢复原来的屏幕方向。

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

FPPX 保存流程，便于交换和复用。当前导出使用明确的版本头、manifest 和 CBOR 模块保存完整节点文档。旧 legacy 格式已经由新版取代，软件支持读取与转换，但不再直接编辑旧格式；普通 V2 仍可读取，导出可升级 V3。

教程包括图形界面编写、节点与连线字段规范、逻辑块、手写数据封装、格式校验与旧文件迁移。裸 JSON 不能只改后缀就当成 FPPX。完整内容见[编写节点文件](docs/node-files/index.md)。配置文件也不自动包含媒体、字体、字幕或插件程序。

## 插件与插件市场

**插件系统仍属实验性功能。** 插件可以增加受限 WASM 处理节点，也可以提供主题、壁纸、AI 配置、语言、图标或 Agent 技能等数据扩展，具体由当前 Android 宿主能力决定。

普通用户可导入本地插件包，检查权限并启用，再到节点编辑器或相关设置中使用。插件市场提供软件源、插件目录、下载和安装入口。使用方法见[本地安装与管理](docs/plugins/usage.md)和[插件市场](docs/plugins/marketplace.md)。

插件卡片右上角显示版本号，点“详情”可查看完整版本、标签与适用范围。启用[Material Studio 示例](plugin_sdk/examples/material-theme/manifest.json)后，进入“管理插件 → 主题和壁纸”，选择“青玉”或“暮色”预览配色和字体。点“应用”后新主题才会生效。

开发者可从[编译第一个插件](docs/plugins/getting-started.md)开始，学习清单、参数表单、处理实现和打包。[软件提供的插件接口全集](docs/plugins/api.md)说明 WASM 入口、宿主调用、操作协议、权限、贡献类型和能力协商；[SDK 文档](docs/plugins/sdk.md)说明构建、验证和发布。

## 其他功能

- [配置库](docs/features/library.md)：保存和交换可复用模板。
- [AI 助手](docs/features/ai.md)：通过已配置的模型理解需求、查询或编辑节点图；需设置模型服务。
- [MCP 服务](docs/features/mcp.md)：为兼容的外部客户端提供工具和资源，默认关闭。
- [队列与日志](docs/features/queue.md)：检查任务状态、实际命令、错误和输出。
- [界面与设置](docs/guide/interface.md)：Android 触屏布局、主题、动态效果、快捷键、通知和处理偏好。

## Android 界面与运行时

在 **设置 → 主题与卡片** 中选择 **液态玻璃** 或 **莫奈**。两套主题都支持跟随系统、浅色和深色。浅色背景默认为纯白，深色默认为深灰。仅在深色下显示“纯黑背景”开关。切换主题会保留自定义配色和玻璃参数。

- **莫奈取色**　在“自定义双色”中分别点选主色和辅色。支持预设色、色相、饱和度、明度滑块和六位十六进制颜色。主色用于按钮与焦点，辅色用于菜单与导航选中项。也可以选择内置配色或自定义单色，单色模式下可开启渐变。Android 12 及以上默认跟随系统动态配色，已有取色偏好会保留。
- **下拉菜单**　点按左侧说明或右侧选择框，菜单会紧贴选择框展开。莫奈用圆角底色和勾号标出当前值。按下卡片时，波纹从触点向外扩散，停在圆角内，松手后卡片回弹。
- **液态玻璃**　底栏、标题栏操作、卡片、输入框、弹窗和开关使用统一材质。卡片默认跟随主题，也可单独选磨砂或实心。Android 13 及以上的硬件加速设备支持折射，Android 12 使用模糊，更低版本和软件渲染使用半透明底色与边缘高光。
- **标题栏操作**　玻璃主题下，右上角的操作共用一个长胶囊。点“更多”时，菜单从图标处展开。在项目、配置库和日志页点放大镜，搜索框会沿标题栏展开，关闭按钮从末端分离。
- **配置库**　在“节点配置”和“快捷配置”之间切换。点放大镜展开搜索，点名称预览。可编辑配置的编辑、应用和更多操作并排显示，放大字体后空间不足时移到名称下方。
- **悬浮底栏**　两套主题的底栏都悬浮在列表上方。横拖后松手可切换页面，莫奈用随手指滑动的色块标出选项，液态玻璃用会伸缩回弹的透镜。玻璃主题页顶部可单独试用底栏。在“设置 → 动态效果”可关闭动画。
- **定制入口**　在“设置 → 导航布局 → 菜单栏显示项”勾选队列、配置库或已启用的插件。项目和设置始终保留。底栏和横屏侧栏使用同一份选择。
- **查看任务**　隐藏队列后，可在项目页的更多菜单开始处理。任务开始后，点右上角的进度环可查看处理状态、进度和进行中、等待中的任务数。需要操作单个任务时，重新显示队列。
- **资源占用**　队列顶部显示 CPU 使用率、已用内存和 GPU 使用率，点按可展开系统监控。系统限制读取时，会标出“应用 CPU”，无法取得的数值显示为“—”。
- **外接键盘**　在“设置 → 快捷键 → 自定义快捷键”中按页面配置组合键。项目和配置库可各自使用 Ctrl+F 搜索，Ctrl+3 打开配置库。队列中 Ctrl+Shift+P 暂停或继续，Ctrl+M 切换系统监控。节点编辑器中 Ctrl+0 适应屏幕，Ctrl+L 自动布局。[完整键表](docs/reference/shortcuts.md)列出了默认组合与生效范围。

更多选项见[外观设置](docs/settings/appearance.md)与[队列操作](docs/features/queue.md)。

- **原生媒体运行时**：libffmpegpp.so 通过 JNI 连接后端；libffmpeg.so 与 libffprobe.so 放在 APK 的 arm64 原生目录并由应用直接执行。
- **处理队列**：支持批量任务、暂停、继续、取消、持久化结果和后台前台服务通知。
- **文件交互**：支持 Android 文档 URI、媒体分享导入、配置导入导出、文件预览和分享。
- **诊断**：日志页、崩溃报告、后端环境检查和非常详细日志均由 Kotlin 设置页控制；分享日志前请检查隐私信息。
- **通知适配**：普通进度通知、Android Live Update、OPPO 流体云和小米超级岛按设备能力选择路径，具体验收见[通知附录](docs/build/android-notifications.md)。

## 下载与安装

Android arm64 APK 可从 [GitHub Releases](https://github.com/lvbaoshigao/FFmpeg_plus_plus/releases) 的 Assets 获取。安装前确认设备为 Android 8.0（API 26）或更高版本并使用 arm64-v8a；企业或测试环境若禁止未知来源安装，请按设备策略授权。

本地构建的 debug APK 适合开发和测试；没有 android/key.properties 时，Release 任务会回退到 debug key 并打印警告，不能作为正式发布或升级包。正式签名步骤见[Android 构建](docs/build/android.md)。

## 从源码构建

~~~sh
git clone --branch mobile_UI https://github.com/lvbaoshigao/FFmpeg_plus_plus.git
cd FFmpeg_plus_plus
~~~

Android/Kotlin 首选流程：先阅读[构建总览](docs/build/index.md)，然后按[Android 构建](docs/build/android.md)准备工具链、交叉编译原生产物、打包 APK，并运行 Kotlin/JVM 与设备验收。便捷入口为：

~~~sh
bash build/build_all.sh android
~~~

如需分步执行：

~~~sh
bash build/android/build_ffmpeg.sh
bash build/android/build_apk.sh release
~~~

Release 构建使用 R8 精简代码和资源，输出 `android/app/build/outputs/apk/release/app-release.apk`。调试包输出为 `android/app/build/outputs/apk/debug/app-debug.apk`。打包脚本会检查 APK 中的 JNI 桥、通知图标、插件 SDK、许可声明和三个原生文件，并报告 APK 与 DEX 的大小。

从仓库根目录运行 `(cd android && ./gradlew :app:testDebugUnitTest :app:lintDebug)` 可执行单元测试和静态检查。完整 JNI 验证步骤见[Android 构建](docs/build/android.md)。

## 目录与文档边界

| 目录 | 负责内容 |
| --- | --- |
| [android](android/) | Kotlin/Compose Android 应用、JNI 接口、设置、队列、插件、AI、MCP 与通知 |
| [server_cpp](server_cpp/CMakeLists.txt) | C++17 后端、媒体调用、FPPX 编解码和插件运行时 |
| [plugin_sdk](plugin_sdk/README.md) | 插件头文件、Schema、示例和构建工具 |
| [build](build/README.md) | Android 原生依赖、APK 和 Gradle 辅助脚本 |
| [docs](docs/index.md) | 介绍、教程与参考手册 |

本分支删除了旧的独立 UI 工程及其构建入口；不要在本分支使用已不存在的旧 UI 目录、包管理文件或桌面产物路径。若要查阅 Windows、Linux 或 macOS 的跨平台产品文档，请切换到 main 的对应文档；那些说明不定义 mobile_UI 的 Android 构建。

只维护文档时不需要构建 APK：

~~~sh
npm --prefix docs ci
npm --prefix docs run docs:dev
~~~

文档构建与验证见[文档维护](docs/deployment/local.md)。

## 完整阅读目录

[开始之前](docs/guide/introduction.md) → [快速模式](docs/features/quick-config.md) → [节点编辑器](docs/nodes/index.md) → [编写节点文件](docs/node-files/index.md) → [插件](docs/plugins/index.md) → [编写插件](docs/plugins/development.md) → [Android 构建](docs/build/android.md) → [术语表](docs/reference/glossary.md)。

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

本分支未打包 Flutter 的 Tabler SVG 图标集。独立第三方资源和依赖按各自许可证分发，适用范围及署名见[第三方声明](THIRD_PARTY_NOTICES.md)。

在「设置 → 关于 FFmpeg++ → 鸣谢与开源许可 → 许可证与声明」中可以离线查看项目许可及随包提供的第三方许可。
