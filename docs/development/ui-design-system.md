# FFmpeg++ 界面设计规范

## 目标与适用范围

FFmpeg++ 是跨平台的专业媒体处理工作台。界面的首要任务是让用户看清素材、编辑处理流程并跟踪任务；视觉特征是**清晰的媒体内容层之上，一层克制的悬浮玻璃导航**。不把节点画布改成装饰性仪表盘，也不改变现有业务、插件、快捷键和用户外观配置。

本轮沿用 Flutter、material_ui / cupertino_ui 和仓库已有的 liquid_glass_widgets 1.17.3 适配版本；不为模仿新版 README 直接覆盖有本地兼容修改的 vendor。参考当前上游 README 中的 iOS 27 胶囊导航、选中镜片、实心内容分组与安全区规则。

### 依据

- [Liquid Glass Widgets README](https://github.com/sdegenaar/liquid_glass_widgets)：
  - **Glass vs. Content — Design Philosophy**：玻璃用于浮动导航和控件，滚动内容卡片使用 `GlassSurfaceStyle.solid`。
  - **Quick Start / MaterialApp**：初始化库；桥接 Material 亮度和透明 Material 宿主。
  - **Platform Support & Accessibility**：减少动态、高对比、44pt 命中区域、键盘与读屏。
- [Apple Materials](https://developer.apple.com/design/human-interface-guidelines/materials) › Liquid Glass：“Don’t use Liquid Glass in the content layer.”
- [Apple Layout](https://developer.apple.com/design/human-interface-guidelines/layout) › Adaptability：字号变化时容器随内容增长，不缩小字体来塞进固定框。
- [Apple Accessibility](https://developer.apple.com/design/human-interface-guidelines/accessibility) › Vision / Mobility / Speech：文字对比度、移动默认 44×44pt、手势替代与键盘路径。
- [Apple Tab bars](https://developer.apple.com/design/human-interface-guidelines/tab-bars)：Tab 用于导航，页面动作保留在工具栏。

Apple 平台约定用于 iOS/macOS；Android、Windows 和 Linux 采用同样的可访问性、层级和材质原则，但不伪造系统窗口行为。桌面继续保留侧栏、窗口控件、可调整面板和专业编辑器快捷键。

## 设计 token

统一定义：`ffmpegpp_gui/lib/theme/app_design_tokens.dart`，经 AppTheme 注入 Material 语义角色。

| 角色 | 浅色 | 深色 | 用途 |
| --- | --- | --- | --- |
| Page | `#F2F2F7` | `#17171A` | 页面基础背景 |
| Content | `#FFFFFF` | `#242428` | 素材、任务、分组、参数和正文 |
| Elevated | `#F7F7FA` | `#303035` | 模态内容与更高一级表面 |
| Input | `#EDEDF2` | `#303035` | 输入井、搜索和表单 |
| Primary text | `#1C1C1E` | `#F5F5F7` | 标题、正文 |
| Secondary text | `#5C5C66` | `#C5C5CE` | 说明、元数据，不能再乘透明度 |

用实际 sRGB 值核算上述三种背景及输入表面：浅色正文最低 **14.58:1**，次要文字最低 **5.66:1**；深色正文最低 **12.06:1**，次要文字最低 **7.66:1**。保留灰色外观的次要文字最低 **4.82:1**。这些数字只描述实体 token，不代表任意壁纸上的半透明像素；玻璃由库的 regular 材质与高对比实体回退维持可读性。

强调色继续来自用户种子色 / Android Monet；成功、警告、错误沿用语义配色并与文字或图标成对出现，不用颜色单独传达状态。显式 theme/gray、渐变、字体、边框和壁纸配置保留。

- 间距：4、8、12、16、24、32。
- 内容卡片默认圆角：26；输入/控件圆角：12；浮动导航使用胶囊。专业节点/画布保留有功能含义的局部几何。
- 字体：系统/用户字体；数据、日志和命令使用等宽字体。标题至少 semibold，不额外引入装饰字体。
- body 基准 14，主应用在系统文字倍率上叠加用户字号（默认 17/14），不在 theme 和 MediaQuery 重复放大。小型许可证最低 11，日志类别最低 11；重要信息不使用 FittedBox 压缩。
- 移动命中区域至少 44×44；桌面基础目标 28×28，密集编辑器保留可达键盘路径。大字时操作区换行，不裁切正文。

## 布局与材质

### 紧凑宽度

```text
┌────────────────────────────┐
│  (页面标题)     (页面动作)   │  悬浮功能层，44px 命中区
│                            │
│  ┌──────────────────────┐  │
│  │ 素材 / 参数 / 任务    │  │  实体内容分组，随文字增长
│  └──────────────────────┘  │
│  ┌──────────────────────┐  │
│  │ 内容与清晰的状态说明  │  │
│  └──────────────────────┘  │
│                            │
│ ( 项目   队列  配置库 设置 ) │  官方 GlassTabBar.bottom
└─────── safe area ───────────┘
```

底栏和子页切换统一走 AppLiquidTabBar，保留原公共条目 API。栏体与选中镜片由 `GlassTabBar.bottom` 一次绘制，不再在库外叠另一层 OC 玻璃。标签与图标同时可见；字号放大时栏体加高并允许两行。内容底部净空与实际胶囊几何同源，避让底部/横向安全区。用户已有导航重排、侧向放置和自动收起设置不丢失。

### 常规宽度

```text
┌────────┬─────────────────────────────────────┐
│        │  标题 / 搜索               页面动作  │
│ 导航栏 ├─────────────────────────────────────┤
│        │                                     │
│        │      实体素材列表 / 任务 / 设置       │
│        │                                     │
│        │  编辑器：元素 │ 画布 │ 属性 / AI     │
└────────┴─────────────────────────────────────┘
```

侧栏和顶栏是玻璃功能层；正文、日志、节点参数和 AI 阅读面板是实体内容。仍能调整窗口大小、键盘操作和拆出独立面板。

### 共享组件约定

- `AppGlassTheme` 挂在 MaterialApp.builder 内、AppMotion 下、Navigator 上：主窗口、route overlay、独立窗口使用同一 iOS 27 preset、Material 亮度与库无障碍上下文。每 Flutter engine 初始化一次 shader，失败可保留磨砂回退。
- `AppCard(...)` 和 `GlassPanel(...)` **默认 solid**，传播实体输入语义，不为每行添加滤镜。
- `GlassPanel.floating(...)` 仅用于导航、工具或悬浮弹层；`MobileGlassPill` 的 solid 参数用于内容控件。旧兼容光学测试必须显式 opt in，而不是把全站内容重新设为 glass。
- 常规模态和密集文本弹窗默认实体背景；浮动短菜单仍可用 regular glass。高对比/减少透明时使用实体回退。
- Slider/Switch 保留成熟的原生 Material 键盘、禁用和松手提交行为；可兼容的短分段控制使用官方 GlassSegmentedControl，长标签/大字号回退可换行布局。不会为“全部换库”丢弃正确交互。
- 标题、搜索和操作组的高度由内容与 text scaler 决定；路径、密钥、图标操作有标签/tooltip；日历和输入表面保持实体。GlassTopBar 的居中搜索可随内容撑高，覆盖默认字号 17/14 再叠加系统 2 倍的实际应用倍率。
- 快捷配置的密集参数弹窗使用同一实体模态 token，向内部控件传播 solid；透明 Material 宿主仅用于避免第二层底色，不代表正文半透明。
- 可搜索下拉框在没有输入和方向键操作时，直接回车保留当前选项且不重复上报；输入过滤或显式键盘高亮后，回车选择当前结果。
- 局部 MediaQuery 的减少动态与根玻璃无障碍配置同时生效；切换实体/玻璃材质时保留输入草稿和焦点。

## 交互质量底线

1. Tab 只导航；新增、导入、运行等是工具动作，避免动作假装成选中页签。
2. Icon-only 控件有 tooltip / 读屏名；选中行提供 selected 语义；日志可用 Enter/Space 操作。
3. 双击/长按等手势有可见或辅助技术替代，不作为唯一入口。
4. 弹出菜单：首项可聚焦、上下键、Return 激活、Escape 退出，并避让安全区和键盘。
5. 空列表说明下一步；筛选无结果提供清除搜索；队列空态提供前往项目入口。信息页不为凑 CTA 添加虚假操作。
6. Toast 可完整换行、有 live region 和关闭控件；读屏模式不强制自动消失。
7. 减少动态时去除放大、弹簧和不必要位移，但保留明确选中状态；减少透明/高对比时不依赖壁纸保持文字对比。
8. 所有设置和用户数据的保存/取消逻辑保持，安装窗口“后台继续”准确表达没有取消安装进程的行为。

## 页面覆盖

主入口包括项目、队列、配置库、设置、日志与插件；下钻包括容器详情、快捷配置、主/旧图编辑器、AI 提供商/模型/高级设置、引用、广告信息、快捷键和崩溃恢复；独立窗口复用同一主题与参数编辑控件。共享 editor kit 覆盖各类音频、视频、图像和输出编辑器，不改动处理算法与节点连线语义。

## 验证

新增 `apple_*_standard_test.dart`、`apple_app_integration_test.dart` 和 `glass_navigation_standard_test.dart` 覆盖实体表面继承、对比度、默认导航、320px/2倍及2.6倍文字、44px目标、输入禁用与最终提交、键盘选择、弹层、减少动态和主题切换保留输入。`apple_ui_preview_test.dart` 使用真实 AppShell 和内存示例素材渲染浅深色预览（示例素材仅测试数据，不写入用户项目）。

建议限并发执行，避免多个 Flutter compiler 生成大临时文件耗尽磁盘：

```bash
cd ffmpegpp_gui
dart analyze lib test
flutter test --no-pub --concurrency=2
flutter test --no-pub --concurrency=2 test/apple_ui_preview_test.dart
flutter build linux --no-pub --debug
```

截图与 Flutter widget 测试不替代 iOS/Android 真机的折射性能、VoiceOver/TalkBack、屏幕键盘及 Reduce Transparency 验收；桌面标准质量不宣称具备 Impeller premium 的任意底层内容折射。

### 2026-12-06 续接验收

本轮完成统一界面的剩余回归修复，保留上一轮 273 个测试文件的分批执行记录，并对其中 33 个曾失败文件完成修复后复测。原始批次日志与后续通过记录分开保留；这是分阶段验收结果。

- 菜单显式模糊和光照参数传到实际玻璃渲染器，实体正文与浮动功能层继续使用各自材质。
- 设置搜索分区标题在 320dp、2 倍文字下完整换行；测试同时检查中英文查询后的布局异常、文字截断、触控范围和配置保存。
- 实体颜色及渐变按真实的 8 位通道转换做精确比较；搜索交互测试在结束检查前释放读屏语义句柄，保留焦点恢复、草稿和几何断言。
- 共享界面验收：17 个文件、181 个用例通过，包含可访问性、键盘、导航、弹层与预览生成。
- 标题完整换行后的补测：4 个文件、21 个用例通过；33 个曾失败文件均已有通过记录，无未解决项。
- `dart analyze lib test`：退出 0，0 错误、0 警告，保留 27 项 info 提示。
- `flutter build linux --no-pub --debug`：最终源码构建退出 0。

完整批次、复测与最终验收的对应关系见[本地验收汇总](../../ffmpegpp_gui/build/apple-ui-validation/continued-validation-summary.json)。已重新生成并检查[移动端浅深色预览](../../ffmpegpp_gui/preview/apple-ui/mobile-light-dark.png)与[桌面端预览](../../ffmpegpp_gui/preview/apple-ui/desktop-light.png)。真机验收范围仍按上文执行。

