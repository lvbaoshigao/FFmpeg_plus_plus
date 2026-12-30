# Qt 桌面快捷键

本页对应 `qt-ui-port` 分支的 Qt 桌面版。点击窗口右上角齿轮，进入「设置 → 快捷键」。也可以在首页搜索框输入 `/settings 快捷键` 并选择匹配项。默认键位来自当前分支的快捷键定义，已有自定义键位会优先保留。

1. 选择作用页面，按操作名或键位筛选。
2. 点击键位框，按下新的组合键。清空键位可以停用操作。行末箭头恢复该项默认值，「重置本页」只恢复当前分组。
3. 可以在多个分组间切换后一起保存。同一页面的冲突会显示两个操作的名称，改好后点击「保存更改」。新键位立即应用到已经打开的标签页。

任务页和节点编辑器都能使用 Ctrl+A。任务页选中素材，节点编辑器选中节点。工作台导航同时作用于首页、任务、队列、配置库、快速配置、插件和日志，因此在这些页面中参与冲突检查。独立编辑器、设置窗口各自使用独立的绑定。输入框、组合键录入框和弹窗优先处理键盘输入。

## 工作台

| 页面 | 常用默认键 | 操作 |
| --- | --- | --- |
| 首页 | Ctrl+S 或 Ctrl+K | 聚焦首页搜索，输入 / 查看命令 |
| 首页 | Ctrl+T、Ctrl+N、Ctrl+O、Ctrl+Shift+I | 新建任务、新建节点项目、打开项目、导入 FPPX |
| 工作台导航 | Alt+Home、Ctrl+1 至 Ctrl+7 | 返回首页，依次打开任务、队列、配置库、设置、编辑器、日志、插件。插件入口需要先启用插件系统 |
| 任务 | Ctrl+O、Ctrl+F、Ctrl+A、Ctrl+I | 导入媒体、搜索、全选或取消全选、反选。反选包括筛选隐藏项 |
| 任务 | Delete、Ctrl+Shift+Delete、Ctrl+Shift+A | 确认移除所选、确认移除全部、将已解析素材加入队列 |
| 队列 | Ctrl+F、Ctrl+Shift+S、Ctrl+P、Ctrl+Shift+X | 搜索、开始等待任务、暂停或继续、全部停止 |
| 队列 | Ctrl+Enter、Ctrl+R、Ctrl+O、Ctrl+D | 开始所选、重试所选、打开输出目录、查看单项任务详情 |
| 配置库 | Ctrl+O、Ctrl+Shift+I、F2、Ctrl+D、Ctrl+Enter、Ctrl+Shift+R | 打开、导入 FPPX、重命名模板、复制模板、应用、恢复草稿 |
| 快速配置 | Ctrl+S、Ctrl+Enter、Ctrl+O、Ctrl+Shift+E、Ctrl+Z、Ctrl+Shift+Z | 保存为模板、应用、导入、导出、撤销应用、重做 |
| 插件 | Ctrl+S 或 Ctrl+F、F5、Ctrl+L、Ctrl+M | 聚焦插件搜索、刷新、本地插件、插件市场 |
| 日志 | Ctrl+F、Ctrl+逗号 | 搜索、打开诊断与存储设置 |
| 设置 | Ctrl+S 或 Ctrl+F、Ctrl+B | 聚焦标题栏设置搜索、切换侧栏 |

Ctrl+S 的作用随当前页面变化。首页用于搜索，设置和插件页用于各自的标题栏搜索，快速配置用于保存为模板，节点编辑器用于保存当前文档。

首页命令列表支持 ↑/↓ 选择、Tab 补全、Enter 打开和 Esc 收起，完整清单见[首页搜索与命令](../guide/search.md)。

在插件页和[插件市场](../plugins/marketplace.md)按 S，可打开标题栏左上角的「软件源(S)」菜单。按 Ctrl+F 展开搜索框后，输入字母 S 不会触发菜单。

清空队列默认没有快捷键。清空前需要确认，包含待处理和被筛选隐藏的任务，保留源文件与输出文件。运行或暂停时无法清空。

## 节点编辑器

| 默认键 | 操作 |
| --- | --- |
| Ctrl+N、Ctrl+O、Ctrl+S、Ctrl+Shift+S、Ctrl+W | 新建标签、打开、保存、另存为、隐藏编辑器 |
| Ctrl+Shift+I、Ctrl+Shift+E、F6、Ctrl+Enter | 导入 FPPX、导出 FPPX、校验流程、入队 |
| Ctrl+1、Ctrl+2、Ctrl+3 | 切换节点库、属性面板、AI 助手 |
| Ctrl+A、Ctrl+Shift+A、Delete | 全选、取消选择、删除 |
| Ctrl+C、Ctrl+V、Ctrl+D | 复制、粘贴、创建副本 |
| Ctrl+Z、Ctrl+Shift+Z 或 Ctrl+Y | 撤销、重做 |
| Ctrl+Home | 依次定位当前标签页的源节点，保持缩放比例 |
| Ctrl+0、Ctrl+=、Ctrl+-、Ctrl+G、Ctrl+M、F11 | 适应画布、放大、缩小、切换网格、小地图、全屏 |
| Alt+方向键、Alt+Shift+H、Alt+Shift+V、Ctrl+L | 向对应边缘对齐、水平分布、垂直分布、自动布局 |

水平居中、垂直居中、端口探测和隐藏逻辑部分可自行绑定。画布平移按键在「设置 → 节点编辑器」中独立设置。菜单标注的字母和 Esc 保留给当前窗口的菜单与取消操作。界面按本机平台显示组合键。

[按页面定义](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/app/shell_shortcuts.cpp) · [画布命令](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/qt-ui-port/qt_app/commands/commands.cpp) · [画布操作](../nodes/canvas.md)
