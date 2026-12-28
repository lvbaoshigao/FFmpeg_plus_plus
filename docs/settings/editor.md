# 编辑器设置

> 适用范围：本页按[当前开发工作区](/reference/versions)核实；已发布安装包的能力与入口请先核对版本边界。

编辑器设置分为两类：一类决定在文件中选择“编辑”后打开的编辑模式，另一类控制节点画布的显示方式与保存行为。“传统布局”仍可使用；传统表单编辑模式在 5.0.0 已标记即将弃用、5.3.6 已移除，两者并非同一功能。历史依据见[版本边界](/reference/versions)。

## 编辑模式设置入口

| 平台 | 入口 |
| --- | --- |
| 桌面 | 设置 → 编辑器 → 编辑模式 / 自动保存 / 快捷键 |
| Android | 设置 → 节点编辑器 → 默认编辑方式 / 横屏编辑 / 自动保存草稿 |

当前提供两种编辑模式：

- **节点编辑器**：图形节点画布，适用于分支、逻辑结构和复杂多步流程。
- **快速模式**：打开[快捷配置向导](../features/quick-config.md)，用于单文件顺序处理。

切换模式主要改变编辑入口，不会自动将复杂节点图转换为顺序链。快速模式遇到分支、逻辑结构或不支持串行编辑的节点时，会提示切换到节点编辑器。

## Android 横屏编辑

点编辑器工具栏的旋转图标可在“横屏编辑”和“跟随系统方向”之间切换。窄屏时图标在底部“添加节点”旁，较宽时在顶部“更多操作”旁。也可以在 **更多操作 → 横屏编辑** 或 **设置 → 节点编辑器 → 横屏编辑** 更改同一选项。下次进入编辑器会沿用选择，退出编辑器后恢复原来的屏幕方向。

横屏布局取决于编辑器的可用宽度。

| 可用宽度 | 横屏布局 |
| --- | --- |
| 小于 480 dp | 保留上下两排操作，面板以弹窗打开 |
| 480 dp 至不足 560 dp | 操作集中在顶栏，可横向滑动查看更多工具，面板以弹窗打开 |
| 至少 560 dp | 添加节点、属性、连线端口、对齐、预览和编辑器操作在画布旁展开 |

侧栏打开时仍可拖动画布或双指缩放。要移动节点或拉线，先轻点画布、点“关闭面板”或按返回收起侧栏。在“添加节点”侧栏点搜索框旁的调节图标，可设置按使用次数排序。选中数据连线后，还能选择将新节点插入这条连线。

旋转屏幕会保留当前编辑内容和撤销记录。点“适应屏幕”查看全图后，旋转屏幕或开合侧栏时会重新调整全图比例。手动平移或缩放后，编辑器会尽量保留视图中心和缩放比例。

## 开启草稿自动保存

在 Android 的 **设置 → 节点编辑器** 开启“自动保存草稿”后，可将保存间隔设为 10 秒、30 秒、1 分钟、2 分钟或 5 分钟，默认 30 秒。有更改时会按间隔写入草稿，离开编辑器时也会尝试保存。若重新打开时发现另一份草稿，可选“恢复草稿”或“保留当前图”。恢复操作可以撤销。

桌面版可按以下步骤设置。

1. 打开“自动保存”。
2. 开启“启用节点编辑器自动保存”。
3. 界面列出 10 秒、30 秒、1 分钟、2 分钟或 5 分钟的保存间隔；当前实现尚未使用该选值，实际在停止编辑约 1.2 秒后保存草稿。
4. 对重要更改仍应执行主动保存；需要交换配置或长期保管时，将配置保存到库或导出。

当前文件、容器和配置库文档编辑器都可保留草稿；配置库文档以稳定的文档标识区分。草稿不会替代主动保存：重新打开对应编辑器时，可自动恢复结构有效的草稿，包括空图和未完成图；主动保存成功或确认放弃更改后才清除草稿。普通关闭或异常退出会保留已写入的草稿。它不会完整备份媒体、任务和外部资源，也不支持编码断点续传。具体交互见[保存与恢复](../nodes/saving.md)。

## 画布显示与操作

Android 的 **设置 → 节点编辑器** 提供以下画布选项。

| 项目 | 如何使用 |
| --- | --- |
| 元素布局：传统/列表 | 选择编辑器元素的排布方式，不改变图执行语义 |
| 逻辑门标准 | 选择 ANSI/IEEE 或 IEC；此选项仅改变逻辑门符号表示方式 |
| 画布小地图 | 在右下角查看整体画布与当前视口；选择区域可跳转 |
| 拖动对齐网格 | 拖动节点时吸附到网格，便于对齐 |
| 移动端界面尺寸 | 设置顶部菜单栏与缩放药丸大小，范围为 50%–160% |

> **画布设置仅影响编辑器界面。** 更改布局、逻辑符号或界面尺寸后，可返回画布检查显示效果；这些选项不是视频参数，不会写入输出画面。

## 桌面元素与属性窗口

元素栏和属性栏均提供独立窗口入口。将其中一栏移出主窗口后，另一栏会使用右侧全部可用高度；将两栏都移出后，画布会占用右侧区域。独立窗口关闭或重新吸附时，对应栏目会恢复。

元素分类包含视频、音频、图片、通用、控制与逻辑、容器；安装并启用节点插件后还会出现插件节点入口。搜索和排序仅作用于当前分类。

## 快捷键

Android 外接键盘可在“设置 → 快捷键 → 自定义快捷键”中按页面配置。节点编辑器支持选择、复制、粘贴、撤销、重做、适应屏幕和自动布局等操作。探测模式与隐藏逻辑部分默认未绑定。不同页面可复用同一组合，完整默认表和作用范围见[快捷键附录](../reference/shortcuts.md)。

### 实现依据

- [Android 编辑器设置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/settings/AppearanceSettings.kt)
- [横屏工具栏与侧栏](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/editor/EditorPage.kt)
- [Android 草稿保存与恢复](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/mobile_UI/android/app/src/main/kotlin/com/ffmpegpp/ffmpegpp_gui/editor/EditorDraft.kt)
- [当前两种编辑模式](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)
- [自动保存选项](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)：`_buildAutosave`
- [实际草稿调度与恢复](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/pipeline_editor_page.dart)：`_scheduleAutosave`、`_setupAutosave`、`_tryRestoreDraft`、`_clearDraft`
- [画布与移动端尺寸设置](https://github.com/lvbaoshigao/FFmpeg_plus_plus/blob/main/ffmpegpp_gui/lib/pages/settings_page.dart)
