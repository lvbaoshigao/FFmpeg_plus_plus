package com.ffmpegpp.ffmpegpp_gui

/** Search metadata is shared by the category list and its search results. */
internal enum class SettingsGroup(val zh: String, val en: String) {
    General("通用", "General"), Appearance("外观", "Appearance"), Layout("布局与动效", "Layout and motion"),
    Processing("处理", "Processing"), Shortcuts("快捷键", "Keyboard shortcuts"), Tools("工具", "Tools"), Ai("AI", "AI"),
    Advanced("高级", "Advanced"), Performance("性能与存储", "Performance and storage"),
    About("关于", "About"),
}

internal data class SettingDestination(
    val id: String, val group: SettingsGroup, val zh: String, val en: String,
    val summaryZh: String, val summaryEn: String, val aliases: String,
) {
    fun searchItem(chinese: Boolean) = SettingSearchItem(
        id, if (chinese) group.zh else group.en, if (chinese) zh else en, if (chinese) summaryZh else summaryEn,
        aliases.split('|') + (if (chinese) summaryEn else summaryZh) +
            if (id == "shortcuts") shortcutSpecs.flatMap { listOf(it.zh, it.en, it.id) } else emptyList(),
        if (chinese) en else zh, if (chinese) group.en else group.zh,
    )
}

internal val settingDestinations = listOf(
    SettingDestination("language", SettingsGroup.General, "语言", "Language",
        "界面与插件语言", "Interface and plugin languages",
        "语言|界面|中文|language|english|chinese|interface|locale|i18n|插件语言|plugin|" +
            "界面语言|简体中文|跟随系统|插件显示语言|语言包|Interface language|Follow system|Plugin display language|Language packs"),
    SettingDestination("theme", SettingsGroup.Appearance, "主题与卡片", "Theme and cards",
        "配色、深浅模式与卡片材质", "Accent, light and dark modes, card material",
        "主题|外观|预设|卡片|卡片样式|材质|透明的液态玻璃|高斯模糊|card style|card material|transparent liquid glass|gaussian blur|液态玻璃|柔和磨砂|简洁实心|莫奈|莫奈取色|自定义双色|自定义单色|内置配色|主色|辅色|颜色选择器|Monet colors|Custom pair|Custom color|Primary|Secondary|Color picker|liquid|frosted|solid|preset|theme|dark|light|深色|浅色|菜单|下拉菜单|药丸|按钮|dropdown|pill|button|动态取色|边框|透明度|明暗|主题色|渐变主题色|渐变终点颜色|gradient end color|gradient accent|themeColor2|accent|color|border|dynamic|Monet|" +
            "主题样式|明暗外观|纯黑背景|深灰|Pure black background|OLED|磨砂玻璃|系统动态取色|自定义主题色|卡片不透明度|卡片边框|边框颜色|边框宽度|导航栏模糊|玻璃清晰度|玻璃光效|液态玻璃预览|导航栏预览|Liquid glass preview|Navigation preview|高光强度|高光位置|边缘光强度|Glass lighting|Highlight intensity|Highlight position|Rim intensity|Theme style|Material 3|Frosted glass|Dynamic color|Custom accent|Card opacity|Card border|Border color|Border width|Navigation blur|Glass clarity|跟随系统"),
    SettingDestination("icon_packs", SettingsGroup.Appearance, "图标包与语言包", "Icon and language packs",
        "选择插件提供的界面资源", "Choose resources supplied by plugins",
        "图标|图标包|插件|导入|icon|icons|pack|import|语言包|locale|" +
            "内置图标|插件显示语言|管理插件|Built-in icons|Plugin display language|Manage plugins"),
    SettingDestination("background", SettingsGroup.Appearance, "背景", "Background",
        "壁纸与不透明度", "Wallpaper and opacity",
        "背景|壁纸|background|wallpaper|图片|image|不透明度|opacity|透明|alpha|" +
            "背景图片|壁纸不透明度|选择壁纸|Background image|Wallpaper opacity|Choose wallpaper"),
    SettingDestination("font", SettingsGroup.Appearance, "字体", "Font",
        "导入字体、字号与字重", "Import fonts, size and weight",
        "字体|字号|字重|font|size|weight|typeface|导入|import|大小|ttf|otf|" +
            "界面字体|系统字体|导入字体|Interface font|System font|Font weight|细体|常规|中等|半粗体|粗体|Semibold|Regular|Medium|ttc"),
    SettingDestination("surfaceStyle", SettingsGroup.Layout, "动态效果", "Motion",
        "转场与动画偏好", "Transitions and animation preferences",
        "动效|动画|动态效果|关闭所有动画效果|关闭动画|disable all animations|animation|motion|reduce motion"),
    SettingDestination("navigationStyle", SettingsGroup.Layout, "导航布局", "Navigation layout",
        "菜单栏显示项、文字与操作按钮位置", "Navigation items, labels and action placement",
        "导航|navigation|导航栏液态玻璃|液态玻璃导航栏|liquid glass navigation|mobileNavLiquidGlassEnabled|侧边栏|sidebar|底部|bottom|位置|placement|自动收起|auto-hide|隐藏菜单栏文字描述|隐藏文字|仅图标|hide navigation labels|hide labels|icons only|右|左|action|side|" +
            "菜单栏显示项|底部菜单|隐藏队列|配置库|插件|任务进度|进度气泡|Navigation items|Hide queue|Presets|Plugins|Task progress|" +
            "菜单栏位置|滑动时自动收起底部导航|底部操作按钮位置|Navigation location|Auto-hide bottom navigation|Bottom action side"),
    SettingDestination("nodeEditorStyle", SettingsGroup.Layout, "节点编辑器", "Node editor",
        "画布网格、节点吸附、编辑模式与草稿自动保存", "Canvas grid, snapping, editing mode and draft autosave",
        "节点编辑器|画布|canvas|背景|grid|逻辑门|gate|ansi|iec|ieee|符号|symbol|药丸|pill|大小|size|尺寸|放大镜|zoom|界面|ui|菜单栏|toolbar|缩放|scale|编辑模式|快速模式|edit|mode|classic|蓝图|blueprint|自动保存|草稿|保存间隔|autosave|draft|save|横屏|landscape|元素布局|节点布局|element layout|traditional|list|小地图|网格|吸附|minimap|snap|对齐|逻辑门符号标准|" +
            "网格样式|点阵|线条|隐藏网格|吸附网格|网格吸附|自由拖动节点|Grid style|Dots|Lines|Hidden|Hide grid|Drag nodes freely|nodeGridStyle|nodeSnap|canvasBg|" +
            "默认编辑方式|横屏编辑|自动保存草稿|画布背景|画布小地图|拖动对齐网格|顶部菜单栏大小|缩放按钮大小|传统|列表|透明|灰色|白色|黑色|Default editor|Landscape editor|Quick mode|Save interval|Canvas background|Canvas minimap|Snap to grid|Toolbar size|Zoom controls|Logic gate symbols|Transparent|Gray|White|Black"),
    SettingDestination("output", SettingsGroup.Processing, "输出目录", "Output folders",
        "导出位置与中间文件目录", "Destination and temporary files",
        "输出|目录|文件夹|output|directory|folder|中间|intermediate|临时|temp|path|路径|SAF|" +
            "默认输出目录|中间文件目录|Default output folder|Intermediate files|选择目录|输入路径|Enter path"),
    SettingDestination("tasks", SettingsGroup.Processing, "任务与通知", "Tasks and notifications",
        "并发、解析线程与系统通知诊断", "Concurrency, probe threads and notification health",
        "任务|并发|同时|线程|task|concurrent|parallel|thread|解析|probe|通知|notification|测试超级岛进度|Test Island progress|OPPO|oppo|流体云|fluid cloud|ColorOS|超级岛|live update|测试|队列|queue|权限|焦点|澎湃|小米|诊断|focus|Xiaomi|HyperOS|progress|permission|" +
            "同时启用任务数|解析线程数|任务完成系统通知|通知权限|系统通知设置|小米超级岛进度|流体云进度|实时更新权限|发送测试通知|测试流体云|测试实时更新|刷新状态|Concurrent tasks|Probe threads|Task completion notifications|System notification settings|HyperOS Island progress|Fluid Cloud progress|Live Updates access|Send test notification|Refresh status"),
    SettingDestination("logs", SettingsGroup.Tools, "日志", "Logs",
        "查看、搜索和导出应用日志", "View, search and export logs",
        "日志|log|logs|输出|output|进度|progress|调试|debug"),
    SettingDestination("crash", SettingsGroup.Tools, "崩溃报告", "Crash report",
        "上次崩溃与设备诊断", "Last crash and device diagnostics",
        "崩溃|错误|堆栈|crash|report|monitor|CPU|GPU|内存|stacktrace"),
    SettingDestination("shortcuts", SettingsGroup.Shortcuts, "自定义快捷键", "Customize shortcuts",
        "全局导航、项目、队列、配置库与节点编辑器", "Navigation, projects, queue, presets and node editor",
        "快捷键|键位|按键|热键|shortcut|keybinding|keyboard|hotkey|key|外接键盘|hotkeys"),
    SettingDestination("ai", SettingsGroup.Ai, "AI 助手与 MCP", "AI assistant and MCP",
        "提供商、模型与工具权限", "Providers, models and tool permissions",
        "ai|mcp|模型|model|api|key|token|openai|anthropic|claude|gpt|提示词|prompt|权限|permission|助手|assistant|端口|port|服务|提供商|provider|deepseek|ollama"),
    SettingDestination("updateSource", SettingsGroup.Advanced, "更新源", "Update source",
        "自动检查、下载与测试版", "Automatic checks, downloads and beta versions",
        "更新源|更新|下载|GitHub|蓝奏云|update|source|download|lanzou|beta|测试版|预发布|" +
            "接收测试版更新|启动时检查更新|自动检查更新|检查更新来源|Include prereleases|Check for updates on startup"),
    SettingDestination("predictiveBack", SettingsGroup.Advanced, "预测式返回", "Predictive back",
        "返回手势与页面预览", "Back gesture and page preview",
        "返回|手势|预测|侧滑|back|gesture|predictive|swipe|返回动画|系统|system"),
    SettingDestination("display", SettingsGroup.Performance, "显示", "Display",
        "高刷新率与系统默认帧率", "High refresh rate or system default",
        "显示|刷新率|高刷|高刷新率|帧率|流畅|顺滑|display|refresh|rate|hz|high|smooth|fps|120|90|144|60|屏幕|screen|" +
            "当前分辨率最高刷新率|Maximum refresh rate at this resolution"),
    SettingDestination("preload", SettingsGroup.Performance, "预加载", "Preload",
        "控制启动时加载的内容", "Choose what loads at startup",
        "预加载|预载|preload|启动|startup|launch|性能|performance|CPU|内存|memory|绘制|渲染|render|加载|load|" +
            "关闭预加载|Disable preloading"),
    SettingDestination("debug", SettingsGroup.Advanced, "调试", "Debug",
        "调试模式、详细日志与保存路径", "Debug mode, detailed logging and log folder",
        "调试|日志|诊断|debug|log|logs|非常详细的日志|详细日志|探针|trace|very verbose logs|verbose|diagnostic|保存|save|" +
            "调试模式|保存日志到文件|日志保存目录|查看日志|崩溃报告|Save logs to disk|Log folder|Open logs|Crash report"),
    SettingDestination("nodeUsage", SettingsGroup.Performance, "节点使用频次", "Node usage frequency",
        "查看和清除节点使用统计", "View and reset node usage counts",
        "节点使用频次|节点使用次数|清除节点使用频次|重置节点使用次数|清空|重置|频次重置|使用统计|排序|node|usage|frequency|count|statistics|reset|clear|ranking"),
    SettingDestination("cache", SettingsGroup.Performance, "清理缓存", "Clear cache",
        "临时文件、导入的字体与壁纸", "Temporary files, imported fonts and wallpapers",
        "缓存|清除|清理|删除|cache|clear|clean|cleanup|purge|reset"),
    SettingDestination("plugins", SettingsGroup.Tools, "插件", "Plugins",
        "启用插件并访问插件管理", "Enable plugins and manage extensions",
        "插件|插件系统|启用插件|实验性功能|plugin|plugins|experimental|webassembly|wasm|sdk|扩展|extension|市场|market|" +
            "管理插件|插件市场|Manage plugins|Plugin marketplace"),
    SettingDestination("about", SettingsGroup.About, "关于 FFmpeg++", "About FFmpeg++",
        "版本、检查更新、赞助与鸣谢", "Version, updates, sponsorship and credits",
        "关于|版本|赞助|捐赠|许可|about|version|sponsor|donate|license|github|blog|作者|author|更新|升级|update|upgrade|检查|check|自动|广告|鸣谢|credits|ads|" +
            "检查更新|发布页|作者博客|赞助项目|鸣谢与开源许可|Check for updates|Releases|Author's blog|Sponsor the project|Credits and licenses"),
)
