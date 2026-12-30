# Qt 插件系统

本章的使用入口以 `qt-ui-port` 分支为准。Qt 插件宿主采用 API 1，兼容性版本为 `6.0.0-beta3`。Flutter `main` 的 SDK 与旧教程另有范围说明，功能是否可用须按目标宿主核对。

插件以 `.fppplugin` 包分发。安装后保持禁用，启用前需要确认权限。主题、语言、节点和独立设置各有自己的应用入口，安装完成不会自动应用全部内容。

## 开始使用

1. 打开 **设置 → 实验性功能**，开启 **启用插件系统**。
2. 在同一处选择已有的插件安装目录。更改目录只切换当前目录，不会搬移或删除原有插件。
3. 在首页输入 `/plugin` 并回车，打开独立插件页面。也可使用顶部视图菜单中的插件入口。
4. 从本地导入 `.fppplugin`，或切到插件市场读取软件源列表。
5. 核对来源、版本、操作系统和权限后安装，再按需启用。

关闭实验开关后，插件入口和 `/plugin` 命令均隐藏且不可用。已安装文件和图中已有节点会保留。

## Qt 当前可用范围

| 扩展 | 当前行为 |
| --- | --- |
| 主题 | 莫奈双种子色、页面和表面颜色、文字与选中颜色、圆角、字体、动画开关和画布背景 |
| 界面语言 | 为已映射的翻译键提供语言、回退和文字方向，未映射文字使用内置翻译 |
| 节点声明 | 在节点库和属性面板显示节点、字段、媒体类型及连接规则 |
| 声明式宿主节点 | `video.crop` 与 `video.flip` 可以编译为 Qt 队列任务 |
| 可视化裁切 | `visual_crop` 属性按钮复用软件内置裁切窗口，应用后支持一次撤销 |
| 独立设置 | 插件声明布尔、整数、数值、字符串或选择字段，已验证值可作为宿主节点的默认参数 |
| 通用 WASM 节点 | 可以读取元数据、编辑和保存，Qt 队列执行适配尚未接通 |

完整边界和开发起点见 [Qt 能力与开发](./qt-capabilities.md)。Qt 当前不接受壁纸、任意样式表、AI 目录、图标包或技能包等插件贡献。独立的 AI 技能页面不代表插件可以调用 AI 工具。

## 查找插件与请求信息

| 首页输入 | 作用 |
| --- | --- |
| `/plugin` | 打开本地插件页 |
| `/plugin 名称` | 定位已安装插件 |
| `/plugin search 名称` | 搜索插件市场中匹配的名称 |
| `/plugin update` | 检查所选软件源中的插件更新 |
| `/help` | 打开当前可用命令与简易教程 |

市场名称补全需要先加载列表。没有匹配名称时显示无结果，检查更新不会自动安装。软件源统一在顶部 **软件源** 菜单管理。请求日志窗口提供可选中的只读文本、**复制日志** 和 **关闭**。

## 阅读路线

- 安装和日常操作见 [安装与使用](./usage.md)。
- 软件源、认证、下载回退和网络错误见 [插件市场](./marketplace.md)。
- 插件作者先看 [Qt 能力与开发](./qt-capabilities.md)，再查 [共享 API 参考](./api.md)。
- Flutter `main` 的旧节点与数据包教程保留在 [开发教程](./development.md)、[数据贡献](./contributions.md) 和 [SDK 工具](./sdk.md)，每页均标明适用范围。

实现依据包括 [Qt 目录服务](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/plugins/API.md)、[市场与安装](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/app/extension_settings.cpp)、[独立插件页面](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/app/extension_browser.inc) 和 [首页命令](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/app/home_search.cpp)。
