# Qt 插件能力与开发

本页面向 `qt-ui-port` 插件作者，按当前 Qt 目录服务、属性面板和任务编译器核对。宿主兼容性版本为 `6.0.0-beta3`，API 为 1。共享 SDK 与原生后端的能力需要目标宿主完成接入后才能用于任务。

## 能力表

| 功能 | Qt 接入状态 | 使用边界 |
| --- | --- | --- |
| 主题 | 可用 | 通过用户选择应用已验证的字段 |
| 语言包 | 可用 | 仅覆盖 Qt 映射的字符串键 |
| 独立设置 | 可用 | 五类字段，可作为新建声明式节点的默认参数 |
| 新节点声明 | 可用 | 节点库、属性字段、保存快照和连接规则 |
| `video.crop` | 可执行 | 整数 `crop_x`、`crop_y`、`crop_w`、`crop_h`，提交前重新验证 |
| `video.flip` | 可执行 | `axis` 取 `horizontal` 或 `vertical` |
| `visual_crop` | 可复用 | 用户点击属性按钮后打开内置窗口，应用写回四个裁切参数 |
| WASM 元数据 | 可用 | 通过原生运行时检查 `Basic_info` 与 `Node_info` |
| 通用 WASM 任务 | 尚未接通 | 可编辑和保存，队列返回缺少执行适配的错误 |
| 受限 FFmpeg 计划 | 原生后端与 SDK 已有 | Qt guest 任务执行接入尚未完成 |
| 响度、静音和自动裁切分析 | 原生后端与 SDK 已有 | Qt 续调未接通，`media_analysis.v1` 当前不可用 |
| 文件与 HTTP 续调 | 尚未接通 | 权限声明不会自动产生 Qt 执行处理器 |
| 其他窗口、菜单和搜索命令 | 无通用贡献接口 | 目前复用窗口仅有声明式裁切属性编辑器 |
| 队列、日志和 AI 工具 | 无通用插件调用接口 | 软件自身或 MCP 的接口不自动暴露给插件 |
| AI 目录、图标包和技能包贡献 | 当前不接受 | 非空贡献返回 `capability_unavailable` |

## 从声明式节点开始

SDK 的 `examples/studio-tools` 展示了 `host_nodes.v1`、独立设置、主题和部分语言翻译。以仓库根目录为当前目录可构建示例。

~~~sh
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/studio-tools --output /tmp/studio-tools.fppplugin --self-test
~~~

该示例不需要通用 WASM 执行适配。在本地插件页导入并启用后，把视频绑定到节点图，再添加画面裁切或镜像翻转节点。连接后加入队列，手动开始并检查输出。

裁切节点声明 `host_action` 为 `video.crop`、`editor` 为 `visual_crop`。媒体源尺寸由宿主提供，插件不能选择任意系统路径。用户点击按钮才会打开裁切窗口。取消不修改图，应用把四个字段作为同一次可撤销编辑写回。

节点参数、插件版本和启用状态在编译任务时重新校验。保存文件中的 `_plugin` 快照用于保留显示与参数，不能作为执行授权。

## 主题与语言

主题使用已有的 `material` 莫奈渲染器。允许的字段如下，具体取值边界以 Qt API 为准。

| 参数组 | 字段 |
| --- | --- |
| 种子色 | `theme_color`、`theme_color2`、`use_theme_color` |
| 界面模式 | `dark_mode`、`pure_black_background`、`canvas_bg` |
| 语义颜色 | `page_color`、`surface_color`、`raised_color`、`text_color`、`muted_color`、`outline_color`、`accent_color`、`selection_color`、`focus_color` |
| 形状 | `card_radius`、`control_radius` |
| 字体 | `font_size`、`font_weight_index`、`font_family` |
| 动画 | `disable_animations` |

颜色为不透明 `#FFRRGGBB`，`theme_color2` 还接受 `null` 来清除第二种子色。圆角范围为 0–32，字号为 12–24，字重索引为 0–4。字体必须已经安装。Qt 不接受壁纸、任意样式表或移动端玻璃材质参数。

纯主题示例可从仓库根目录构建。

~~~sh
python3 plugin_sdk/tools/build_plugin.py --example plugin_sdk/examples/material-theme --output /tmp/material-theme.fppplugin --self-test
~~~

语言包声明 `language_packs.v1`，提供 locale、fallback、direction 和 strings。Qt 映射的键位于 `qt_app/app/language_keys.inc`，未映射文字保持内置翻译。禁用插件后该语言选择失效。不要根据 Flutter AppStrings 的完整键表推断 Qt 覆盖范围。

## 独立设置与操作系统

`settings.v1` 支持 boolean、integer、number、string 和 select。启用且有效的插件可在详情打开 **设置与节点**。字段值经过验证后保存，并用于对应的新建宿主节点默认参数。

清单的 `platforms` 可声明 `windows`、`linux`、`macos` 和 `android`。强行安装只允许保存不兼容包，包保持禁用，启用和任务编译仍检查当前系统。版本、权限、依赖和包完整性检查继续执行。

## 验证自己的包

1. 在 SDK 中运行打包自测，检查非零退出码，不沿用旧产物。
2. 在隔离安装目录导入，核对身份、版本、系统限制和权限。
3. 验证启用、禁用、设置保存与取消、升级和回滚。
4. 对声明式节点检查实际媒体输出，以及裁切窗口的取消、应用与撤销。
5. 对通用 WASM 包区分元数据校验与真实任务执行。Node 自测和原生后端测试均不能代替 Qt 队列端到端验证。

完整实现参考位于仓库的 `qt_app/plugins/API.md`、`qt_app/plugins/manifest_validation.cpp`、`qt_app/app/extension_settings.cpp`、`qt_app/app/task_queue_graph.cpp` 和 `plugin_sdk/examples/studio-tools`。
