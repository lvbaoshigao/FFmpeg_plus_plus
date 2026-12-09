import '../plugins/plugin_language_pack.dart';

/// 全局多语言字符串
/// 使用: Strings.of(context).xxx 或直接 Strings.zh / Strings.en
class AppStrings {
  final String lang;
  final String _locale;
  const AppStrings(this.lang) : _locale = lang;
  const AppStrings._localized(this.lang, this._locale);

  static const zh = AppStrings('zh');
  static const en = AppStrings('en');

  factory AppStrings.of(String locale) {
    final registry = PluginLanguageRegistry.instance;
    final effective = registry.effectiveLocale(locale);
    return AppStrings._localized(registry.fallbackFor(effective), effective);
  }

  String _tr(String key, String fallback) =>
      PluginLanguageRegistry.instance.resolve(_locale, key, fallback);
  bool get isZh => lang == 'zh';

  String get extensionImports =>
      _tr('extensionImports', isZh ? 'API 与技能包' : 'API & Agent Skills');
  String get iconPacks => _tr('iconPacks', isZh ? '图标包' : 'Icon packs');
  String get pluginLanguage =>
      _tr('pluginLanguage', isZh ? '插件语言' : 'Plugin language');
  String get followAppLanguage =>
      _tr('followAppLanguage', isZh ? '跟随软件语言' : 'Follow app language');
  String get manageExtensions => _tr(
    'manageExtensions',
    isZh ? '导入 / 管理扩展包' : 'Import / manage extension packages',
  );
  String get languagePackHint => _tr(
    'languagePackHint',
    isZh ? '启用语言包插件后，新语言会出现在上方列表。未翻译文字按语言包声明回退。' : 'Enable a language pack plugin to add its language above. Missing translations use the pack fallback.',
  );

  // ── 侧边栏 ──
  String get navProjects =>
      _tr('navProjects', lang == 'zh' ? '项目' : 'Projects');
  String get navQueue => _tr('navQueue', lang == 'zh' ? '处理队列' : 'Queue');
  String get navSettings =>
      _tr('navSettings', lang == 'zh' ? '设置' : 'Settings');
  String get navPlugins => _tr('navPlugins', isZh ? '插件' : 'Plugins');
  String get experimentalFeatures =>
      _tr('experimentalFeatures', isZh ? '实验性功能' : 'Experimental features');
  String get pluginsEnabledLabel =>
      _tr('pluginsEnabledLabel', isZh ? '启用插件系统' : 'Enable plugins');
  String get pluginsEnabledHint => _tr(
    'pluginsEnabledHint',
    isZh ? '在侧栏或底栏显示插件，允许加载已启用的插件。关闭后停止插件并隐藏入口。' : 'Show Plugins in navigation and allow enabled plugins to load. Turning this off stops plugins and hides the destination.',
  );
  String get backendConnected =>
      _tr('backendConnected', lang == 'zh' ? '后端已连接' : 'Backend connected');
  String get navCollapse =>
      _tr('navCollapse', lang == 'zh' ? '收起侧边栏' : 'Collapse sidebar');
  String get navExpand =>
      _tr('navExpand', lang == 'zh' ? '展开侧边栏' : 'Expand sidebar');

  // ── 项目页 ──
  String get addVideo => _tr('addVideo', lang == 'zh' ? '添加文件' : 'Add File');
  String get noVideos =>
      _tr('noVideos', lang == 'zh' ? '还没有添加文件' : 'No files added');
  String get clickAdd => _tr(
    'clickAdd',
    lang == 'zh' ? '点击上方「添加文件」按钮开始' : 'Click Add File to start',
  );
  String get probing => _tr('probing', lang == 'zh' ? '解析中...' : 'Probing...');
  String get edit => _tr('edit', lang == 'zh' ? '编辑' : 'Edit');
  String get addToQueue =>
      _tr('addToQueue', lang == 'zh' ? '加入处理队列' : 'Add to queue');
  String get remove => _tr('remove', lang == 'zh' ? '移除' : 'Remove');
  String get dropToAdd =>
      _tr('dropToAdd', lang == 'zh' ? '松开以添加文件' : 'Drop to add files');
  String get dragDropHint => _tr(
    'dragDropHint',
    lang == 'zh' ? '或拖拽文件到此处' : 'or drag & drop files here',
  );
  String get noMatch =>
      _tr('noMatch', lang == 'zh' ? '未找到匹配的文件' : 'No matching files');
  String get searchVideos =>
      _tr('searchVideos', lang == 'zh' ? '搜索文件...' : 'Search files...');
  String get probingVideo =>
      _tr('probingVideo', lang == 'zh' ? '正在探测文件信息…' : 'Probing file…');
  String get probingHint => _tr(
    'probingHint',
    lang == 'zh' ? '大文件首调需要数秒到数十秒，请勿关闭' : 'Large files may take seconds to tens of seconds on first probe — please don\'t close',
  );
  String get search => _tr('search', lang == 'zh' ? '搜索' : 'Search');
  String get close => _tr('close', lang == 'zh' ? '关闭' : 'Close');
  String get selectAll => _tr('selectAll', lang == 'zh' ? '全选' : 'Select all');
  String get deselectAll =>
      _tr('deselectAll', lang == 'zh' ? '取消全选' : 'Deselect all');
  String get deleteSelected =>
      _tr('deleteSelected', lang == 'zh' ? '删除选中' : 'Delete selected');

  // ── 队列页 ──
  String get startProcessing =>
      _tr('startProcessing', lang == 'zh' ? '开始处理' : 'Start');
  String get cancelAll =>
      _tr('cancelAll', lang == 'zh' ? '取消全部' : 'Cancel All');
  String get clearCompleted =>
      _tr('clearCompleted', lang == 'zh' ? '清除已完成' : 'Clear done');
  String get clearAll => _tr('clearAll', lang == 'zh' ? '移除所有' : 'Remove all');
  String get emptyQueue =>
      _tr('emptyQueue', lang == 'zh' ? '处理队列为空' : 'Queue empty');
  String get emptyQueueHint => _tr(
    'emptyQueueHint',
    lang == 'zh' ? '在项目页添加文件并点击 ▶ 按钮' : 'Add files in Projects and click ▶',
  );
  String get pending => _tr('pending', lang == 'zh' ? '等待中' : 'Pending');
  String get processing =>
      _tr('processing', lang == 'zh' ? '处理中' : 'Processing');
  String get completed => _tr('completed', lang == 'zh' ? '已完成' : 'Completed');
  String get failed => _tr('failed', lang == 'zh' ? '失败' : 'Failed');
  String get cancelled => _tr('cancelled', lang == 'zh' ? '已取消' : 'Cancelled');
  String get remaining => _tr('remaining', lang == 'zh' ? '剩余' : 'Remaining');
  String get cancel => _tr('cancel', lang == 'zh' ? '取消' : 'Cancel');
  // ── 队列任务卡片 / 展开详情 ──
  String get qInput => _tr('qInput', lang == 'zh' ? '输入' : 'Input');
  String get qOutput => _tr('qOutput', lang == 'zh' ? '输出' : 'Output');
  String get qLogs => _tr('qLogs', lang == 'zh' ? '日志' : 'Logs');
  String get qError => _tr('qError', lang == 'zh' ? '错误' : 'Error');
  String get qWeight => _tr('qWeight', lang == 'zh' ? '字重' : 'Weight');
  String get qOpenFolder =>
      _tr('qOpenFolder', lang == 'zh' ? '打开文件夹' : 'Open Folder');
  String get qOpenFile => _tr('qOpenFile', lang == 'zh' ? '打开文件' : 'Open File');
  String get qErrorDetails =>
      _tr('qErrorDetails', lang == 'zh' ? '错误信息' : 'Error Details');
  String get qPipeline =>
      _tr('qPipeline', lang == 'zh' ? '处理流水线' : 'Processing Pipeline');
  String get qFileInfo => _tr('qFileInfo', lang == 'zh' ? '文件信息' : 'File Info');
  String get qTechStats =>
      _tr('qTechStats', lang == 'zh' ? '技术参数' : 'Technical Stats');
  String get qAdvanced =>
      _tr('qAdvanced', lang == 'zh' ? '高级信息' : 'Advanced Info');
  String get qCommand => _tr('qCommand', lang == 'zh' ? '命令' : 'Command');
  String get qLegendPending =>
      _tr('qLegendPending', lang == 'zh' ? '未开始' : 'Pending');
  String get qLegendProcessing =>
      _tr('qLegendProcessing', lang == 'zh' ? '进行中' : 'Processing');
  String get qLegendCompleted =>
      _tr('qLegendCompleted', lang == 'zh' ? '已完成' : 'Completed');
  String get qProgress => _tr('qProgress', lang == 'zh' ? '进度' : 'Progress');
  String get qFps => _tr('qFps', 'FPS');
  String get qBitrate => _tr('qBitrate', lang == 'zh' ? '码率' : 'Bitrate');
  String get qSize => _tr('qSize', lang == 'zh' ? '大小' : 'Size');

  /// 数值占位符：中文界面用「—」，避免详情里残留英文 / N/A
  String get qNone => _tr('qNone', lang == 'zh' ? '—' : 'N/A');
  // ── 队列任务卡展开详情（2026-11-15 重排）──
  // 概览条：把「耗时 / 输出大小 / 帧数」三项提到最上面 —— 它们原先散落在
  // 「技术参数」网格里，与 FPS、码率同级，但用户点开卡片最先想知道的就是
  // 「跑了多久、出来多大」。
  String get qElapsed => _tr('qElapsed', lang == 'zh' ? '耗时' : 'Elapsed');
  String get qDuration => _tr('qDuration', lang == 'zh' ? '总时长' : 'Duration');
  String get qFrames => _tr('qFrames', lang == 'zh' ? '帧数' : 'Frames');
  String get qSteps => _tr('qSteps', lang == 'zh' ? '步骤' : 'Steps');
  String get qCopy => _tr('qCopy', lang == 'zh' ? '复制' : 'Copy');
  String get qCopied =>
      _tr('qCopied', lang == 'zh' ? '已复制到剪贴板' : 'Copied to clipboard');
  String get qNoLogs =>
      _tr('qNoLogs', lang == 'zh' ? '暂无日志输出' : 'No log output');
  String get qNoCommand =>
      _tr('qNoCommand', lang == 'zh' ? '暂无命令记录' : 'No command recorded');
  String get qLines => _tr('qLines', lang == 'zh' ? '行' : 'lines');
  // Debug
  String get dDebug => _tr('dDebug', lang == 'zh' ? '调试' : 'Debug');
  String get dDebugMode =>
      _tr('dDebugMode', lang == 'zh' ? '调试模式' : 'Debug mode');
  String get dSaveLogs => _tr('dSaveLogs', lang == 'zh' ? '保存日志' : 'Save logs');
  String get dLogPath => _tr('dLogPath', lang == 'zh' ? '日志路径' : 'Log path');
  // Background
  String get bgOpacity =>
      _tr('bgOpacity', lang == 'zh' ? '背景不透明度' : 'BG Opacity');
  String get cardOpacity =>
      _tr('cardOpacity', lang == 'zh' ? '卡片不透明度' : 'Card Opacity');
  // 「外观 → 背景」卡片的操作文案（见 settings_page 的 _ThemeBackgroundSection）。
  // 原实现只有一个可点的整行 + 一个小叉号：既没有预览，「更换 / 清空」两个动作
  // 也没有任何文字说明。这里补齐预览标题与两个明确的操作按钮文案。
  String get bgCurrent =>
      _tr('bgCurrent', lang == 'zh' ? '当前背景' : 'Current background');
  String get bgChoose =>
      _tr('bgChoose', lang == 'zh' ? '选择图片' : 'Choose image');
  String get bgReplace =>
      _tr('bgReplace', lang == 'zh' ? '更换图片' : 'Replace image');
  String get bgEmptyHint => _tr(
    'bgEmptyHint',
    lang == 'zh' ? '未设置背景，使用主题底色' : 'No background — theme color in use',
  );
  String get bgAnimationTooLarge => _tr(
    'bgAnimationTooLarge',
    lang == 'zh' ? '动画壁纸超过安全缩放上限，请先缩小图像尺寸后再导入。' : 'Animated wallpaper exceeds the safe resize limit. Reduce its dimensions first.',
  );
  String get canvasBgLabel =>
      _tr('canvasBgLabel', lang == 'zh' ? '画布背景' : 'Canvas Background');
  String get glassBlur => _tr('glassBlur', lang == 'zh' ? '模糊' : 'Blur');
  // ── 主题设置（模式 / 主题色 / 背景 / 样式） ──
  String get themeMode => _tr('themeMode', lang == 'zh' ? '模式' : 'Mode');
  String get themeDynamicColor => _tr(
    'themeDynamicColor',
    lang == 'zh' ? '动态取色（Monet）' : 'Dynamic color (Monet)',
  );
  String get themeDynamicColorHint => _tr(
    'themeDynamicColorHint',
    lang == 'zh'
        ? '跟随系统壁纸生成主题色（Material You）'
        : 'Theme colors derived from your wallpaper (Material You)',
  );
  String get themeDynamicOn => _tr(
    'themeDynamicOn',
    lang == 'zh'
        ? '动态取色已开启，自定义主题色不生效'
        : 'Dynamic color active — custom colors are ignored',
  );
  String get cardStyleScope => _tr(
    'cardStyleScope',
    lang == 'zh'
        ? '作用于 设置 / 项目 / 处理队列 / 配置库 的卡片'
        : 'Applies to cards in Settings, Projects, Queue and Config Library',
  );
  // 触发按钮宽度有限（见 settings_page 的 _kMenuWidth）：这里保持 5 个汉字
  // 以内，保证下拉框内当前值完整显示不被截断（「纯色」语义由图标与说明承担）。
  String get surfaceStyleTheme =>
      _tr('surfaceStyleTheme', lang == 'zh' ? '跟随主题色' : 'Follow theme');
  String get surfaceStyleLiquid =>
      _tr('surfaceStyleLiquid', lang == 'zh' ? '液态玻璃' : 'Liquid glass');
  String get surfaceStyleGray =>
      _tr('surfaceStyleGray', lang == 'zh' ? '灰色' : 'Gray');
  String get pillStyleLabel =>
      _tr('pillStyleLabel', lang == 'zh' ? '顶部药丸样式' : 'Top pill style');
  // ── 菜单栏位置（仅移动端）──
  // 「自动」按屏幕横纵比判定（宽屏 → 左侧竖排导轨），三个显式方向可强制指定。
  String get navPlacementLabel =>
      _tr('navPlacementLabel', lang == 'zh' ? '菜单栏位置' : 'Nav position');
  String get navPlacementAuto =>
      _tr('navPlacementAuto', lang == 'zh' ? '自动' : 'Auto');
  String get navPlacementBottom =>
      _tr('navPlacementBottom', lang == 'zh' ? '底部' : 'Bottom');
  String get navPlacementLeft =>
      _tr('navPlacementLeft', lang == 'zh' ? '左侧' : 'Left');
  String get navPlacementRight =>
      _tr('navPlacementRight', lang == 'zh' ? '右侧' : 'Right');
  String get navPlacementScope => _tr(
    'navPlacementScope',
    lang == 'zh'
        ? '宽屏（平板 / 横屏）自动改为左侧竖排（仅移动端）'
        : 'Wide screens switch to a left rail (mobile only)',
  );
  // ── 底部悬浮动作按钮所在侧（仅移动端）──
  // 例：AI 提供商详情页底部的「获取模型 / 添加模型」两颗圆形按钮。
  // 菜单栏与按钮分开摆放，按钮整体靠左或靠右，左撇子可改左侧。
  String get bottomActionSideLabel => _tr(
    'bottomActionSideLabel',
    lang == 'zh' ? '底部动作按钮位置' : 'Bottom action buttons',
  );
  String get bottomActionSideScope => _tr(
    'bottomActionSideScope',
    lang == 'zh' ? 'AI 配置等子页面底部的圆形动作按钮统一放在该侧（左撇子可改左侧）' : 'Circular action buttons on sub-page bottoms (e.g. AI config) sit on this side',
  );
  String get bottomActionSideLeft =>
      _tr('bottomActionSideLeft', lang == 'zh' ? '左侧' : 'Left');
  String get bottomActionSideRight =>
      _tr('bottomActionSideRight', lang == 'zh' ? '右侧' : 'Right');
  // ── 显示（仅移动端）──
  String get displayLabel =>
      _tr('displayLabel', lang == 'zh' ? '显示' : 'Display');
  String get highRefreshRateLabel =>
      _tr('highRefreshRateLabel', lang == 'zh' ? '高刷新率' : 'High refresh rate');
  String get highRefreshRateHint => _tr(
    'highRefreshRateHint',
    lang == 'zh' ? '在支持 90 / 120 / 144Hz 的屏幕上按屏幕最高刷新率渲染；关闭则交还系统默认（更省电）' : "Render at the display's highest refresh rate (90/120/144Hz). Turn off to let the system decide (saves power).",
  );
  String get nodeEditorStyleLabel =>
      _tr('nodeEditorStyleLabel', lang == 'zh' ? '节点编辑器' : 'Node editor');
  String get gateStdLabel =>
      _tr('gateStdLabel', lang == 'zh' ? '逻辑门符号标准' : 'Gate symbol standard');
  String get canvasFollowGlobal =>
      _tr('canvasFollowGlobal', lang == 'zh' ? '跟随全局' : 'Follow global');
  String get canvasGray => _tr('canvasGray', lang == 'zh' ? '灰色' : 'Gray');
  String get canvasBlack => _tr('canvasBlack', lang == 'zh' ? '黑色' : 'Black');
  String get canvasWhite => _tr('canvasWhite', lang == 'zh' ? '白色' : 'White');
  // 卡片材质独立于全局主题预设。
  String get cardStyleLabel =>
      _tr('cardStyleLabel', lang == 'zh' ? '卡片样式' : 'Card Style');
  String get cardMaterialLiquidGlass => _tr(
    'cardMaterialLiquidGlass',
    isZh ? '跟随主题的液态玻璃' : 'Theme-tinted liquid glass',
  );
  String get cardMaterialTransparentLiquidGlass => _tr(
    'cardMaterialTransparentLiquidGlass',
    isZh ? '透明的液态玻璃' : 'Transparent liquid glass',
  );
  String get cardMaterialFrosted => _tr(
    'cardMaterialFrosted',
    isZh ? '跟随主题色的高斯模糊' : 'Theme-tinted Gaussian blur',
  );
  String get cardMaterialSolid =>
      _tr('cardMaterialSolid', isZh ? '跟随主题色' : 'Theme color');
  String get cardMaterialIndependentHint => _tr(
    'cardMaterialIndependentHint',
    isZh ? '仅改变卡片材质，独立于主题预设；切换主题样式后仍保留此选择。' : 'Changes card material independently of the theme preset. Changing theme style keeps this choice.',
  );
  String get cardMaterialSaveFailed => _tr(
    'cardMaterialSaveFailed',
    isZh
        ? '卡片样式未能保存，请检查可用存储空间。'
        : 'Could not save the card style. Check available storage.',
  );
  // 预测式返回（Android 14+）
  String get predictiveBack =>
      _tr('predictiveBack', lang == 'zh' ? '预测式返回' : 'Predictive back');
  String get predictiveBackHint => _tr(
    'predictiveBackHint',
    lang == 'zh'
        ? '侧滑返回时预览上一页（Android 14+，Android 16 原生手势）'
        : 'Preview the previous screen when swiping back (Android 14+ gesture)',
  );
  // ── 设置页 ──
  String get settingsTitle =>
      _tr('settingsTitle', lang == 'zh' ? '设置' : 'Settings');
  String get language => _tr('language', lang == 'zh' ? '语言' : 'Language');
  String get font => _tr('font', lang == 'zh' ? '字体' : 'Font');
  String get ffmpegSettings =>
      _tr('ffmpegSettings', lang == 'zh' ? 'FFmpeg' : 'FFmpeg');
  String get output => _tr('output', lang == 'zh' ? '输出' : 'Output');
  String get darkMode => _tr('darkMode', lang == 'zh' ? '暗色模式' : 'Dark Mode');
  String get accentColor =>
      _tr('accentColor', lang == 'zh' ? '主题色' : 'Accent Color');
  String get fontFamily =>
      _tr('fontFamily', lang == 'zh' ? '字体名称' : 'Font Family');
  String get fontSize => _tr('fontSize', lang == 'zh' ? '字号' : 'Font Size');

  // ── 软件信息 ──
  String get languageInterface =>
      _tr('languageInterface', lang == 'zh' ? '界面语言' : 'Interface Language');
  String get ffmpegFound =>
      _tr('ffmpegFound', lang == 'zh' ? 'FFmpeg 已检测到' : 'FFmpeg detected');
  String get ffmpegNotFound =>
      _tr('ffmpegNotFound', lang == 'zh' ? 'FFmpeg 未检测到' : 'FFmpeg not found');
  String get recheck => _tr('recheck', lang == 'zh' ? '重新检测' : 'Re-check');
  String get ffmpegPath =>
      _tr('ffmpegPath', lang == 'zh' ? 'FFmpeg 路径' : 'FFmpeg path');
  String get ffprobePath =>
      _tr('ffprobePath', lang == 'zh' ? 'FFprobe 路径' : 'FFprobe path');
  String get outputDir =>
      _tr('outputDir', lang == 'zh' ? '默认输出目录' : 'Default output dir');
  String get save => _tr('save', lang == 'zh' ? '保存' : 'Save');

  // About
  String get aboutTitle => _tr('aboutTitle', lang == 'zh' ? '关于' : 'About');
  String get aboutVersion =>
      _tr('aboutVersion', lang == 'zh' ? '版本' : 'Version');
  String get aboutBuildDate =>
      _tr('aboutBuildDate', lang == 'zh' ? '编译日期' : 'Build Date');
  String get aboutBlog => _tr('aboutBlog', lang == 'zh' ? '作者博客' : 'Blog');
  String get aboutGithub =>
      _tr('aboutGithub', lang == 'zh' ? '开源地址' : 'GitHub');
  String get aboutSponsor =>
      _tr('aboutSponsor', lang == 'zh' ? '赞助支持' : 'Sponsor');
  String get aboutSponsorBtn =>
      _tr('aboutSponsorBtn', lang == 'zh' ? '查看收款码' : 'View QR Codes');
  String get aboutBlogLink =>
      _tr('aboutBlogLink', lang == 'zh' ? '博客' : 'Blog');
  String get aboutThanks => _tr(
    'aboutThanks',
    lang == 'zh' ? '感谢您的支持！' : 'Thank you for your support!',
  );
  String get aboutWxTitle =>
      _tr('aboutWxTitle', lang == 'zh' ? '微信收款码' : 'WeChat Pay');
  String get aboutZfbTitle =>
      _tr('aboutZfbTitle', lang == 'zh' ? '支付宝收款码' : 'Alipay');
  String get aboutClose => _tr('aboutClose', lang == 'zh' ? '关闭' : 'Close');
  String get aboutZoomHint =>
      _tr('aboutZoomHint', lang == 'zh' ? '点击放大' : 'Tap to zoom');
  String get aboutSponsorDescription => _tr(
    'aboutSponsorDescription',
    isZh ? '微信 / 支付宝收款码' : 'WeChat / Alipay QR codes',
  );
  String get aboutPaymentLoading =>
      _tr('aboutPaymentLoading', isZh ? '正在加载收款牌' : 'Loading payment model');
  String get aboutPaymentModelUnavailable => _tr(
    'aboutPaymentModelUnavailable',
    isZh
        ? '收款牌暂时无法显示，已打开原图。'
        : 'The model is unavailable. Showing the original QR image.',
  );
  String get aboutPaymentImageHint => _tr(
    'aboutPaymentImageHint',
    isZh ? '双指缩放或滚轮放大原图' : 'Pinch or scroll to zoom the original image',
  );
  String get aboutPaymentModelHint => _tr(
    'aboutPaymentModelHint',
    isZh ? '拖动旋转 · 双指或滚轮缩放' : 'Drag to rotate · Pinch or scroll to zoom',
  );
  String get aboutPaymentZoomOut =>
      _tr('aboutPaymentZoomOut', isZh ? '缩小' : 'Zoom out');
  String get aboutPaymentResetView =>
      _tr('aboutPaymentResetView', isZh ? '重置视角' : 'Reset view');
  String get aboutPaymentZoomIn =>
      _tr('aboutPaymentZoomIn', isZh ? '放大' : 'Zoom in');
  String get aboutPaymentBackToModel =>
      _tr('aboutPaymentBackToModel', isZh ? '返回收款牌' : 'Back to model');
  String get aboutPaymentViewOriginal =>
      _tr('aboutPaymentViewOriginal', isZh ? '查看原图' : 'View original image');
  String get aboutPaymentKeyboardHint => _tr(
    'aboutPaymentKeyboardHint',
    isZh ? '方向键旋转，空格翻面，Home 重置，加减键缩放。也可使用下方按钮。' : 'Arrow keys rotate, Space flips, Home resets, plus and minus zoom. Buttons are also available below.',
  );
  String get aboutPaymentImageUnavailable => _tr(
    'aboutPaymentImageUnavailable',
    isZh
        ? '收款码加载失败，请关闭后重试。'
        : 'Could not load the QR image. Close and try again.',
  );
  String get aboutReferences =>
      _tr('aboutReferences', lang == 'zh' ? '引用' : 'Attribution');
  String get aboutReferencesTitle =>
      _tr('aboutReferencesTitle', lang == 'zh' ? '引用项目' : 'Projects Used');
  String get aboutReferencesIntro => _tr(
    'aboutReferencesIntro',
    lang == 'zh'
        ? '本应用使用了以下开源项目，特此致谢：'
        : 'This app uses the following open-source projects:',
  );
  String get checkUpdate =>
      _tr('checkUpdate', lang == 'zh' ? '检查更新' : 'Check for Updates');
  String get checking =>
      _tr('checking', lang == 'zh' ? '检查中...' : 'Checking...');
  String get updateAvailable =>
      _tr('updateAvailable', lang == 'zh' ? '发现新版本' : 'Update Available');
  String get alreadyLatest =>
      _tr('alreadyLatest', lang == 'zh' ? '已是最新版本' : 'Already up to date');
  String get updateFailed =>
      _tr('updateFailed', lang == 'zh' ? '检查更新失败' : 'Update check failed');
  String get goDownload =>
      _tr('goDownload', lang == 'zh' ? '前往下载' : 'Go to Download');

  // ── 步骤编辑器 ──
  String get intermediateDir =>
      _tr('intermediateDir', lang == 'zh' ? '中间文件目录' : 'Intermediate Dir');
  String get intermediateHint => _tr(
    'intermediateHint',
    lang == 'zh' ? '为空则使用系统临时目录' : 'Empty = system temp',
  );

  // ── 流程图编辑器 ──

  // ── 容器 ──
  String get container => _tr('container', lang == 'zh' ? '容器' : 'Container');
  String get containerFromFolder =>
      _tr('containerFromFolder', lang == 'zh' ? '从文件夹创建' : 'From Folder');
  String get containerFromFiles =>
      _tr('containerFromFiles', lang == 'zh' ? '选择文件创建' : 'From Files');
  String get containerEnter =>
      _tr('containerEnter', lang == 'zh' ? '进入' : 'Enter');
  String get containerFiles =>
      _tr('containerFiles', lang == 'zh' ? '个文件' : ' files');
  String get containerSortName =>
      _tr('containerSortName', lang == 'zh' ? '按名称' : 'By Name');
  String get containerSortSize =>
      _tr('containerSortSize', lang == 'zh' ? '按大小' : 'By Size');
  String get containerSortDuration =>
      _tr('containerSortDuration', lang == 'zh' ? '按时长' : 'By Duration');
  String get containerAddFiles =>
      _tr('containerAddFiles', lang == 'zh' ? '添加文件' : 'Add Files');
  String get containerQueueAll =>
      _tr('containerQueueAll', lang == 'zh' ? '全部加入队列' : 'Queue All');

  // ── MCP / AI ──
  String get mcpTitle =>
      _tr('mcpTitle', lang == 'zh' ? 'MCP / AI' : 'MCP / AI');
  String get mcpPort => _tr('mcpPort', lang == 'zh' ? '端口' : 'Port');
  String get aiApiKey => _tr('aiApiKey', lang == 'zh' ? 'API Key' : 'API Key');
  String get aiApiUrl => _tr('aiApiUrl', lang == 'zh' ? 'API 地址' : 'API URL');
  String get aiModel => _tr('aiModel', lang == 'zh' ? '模型' : 'Model');
  String get aiProvider =>
      _tr('aiProvider', lang == 'zh' ? 'API 格式' : 'API Format');
  String get aiPing => _tr('aiPing', lang == 'zh' ? '测试连接' : 'Ping');
  String get aiListModels =>
      _tr('aiListModels', lang == 'zh' ? '获取模型列表' : 'List Models');
  String get aiChatTitle =>
      _tr('aiChatTitle', lang == 'zh' ? 'AI 助手' : 'AI Assistant');
  String get aiChatHint => _tr(
    'aiChatHint',
    lang == 'zh' ? '描述你想对媒体文件做的处理...' : 'Describe what processing you want...',
  );
  String get aiNotConfigured => _tr(
    'aiNotConfigured',
    lang == 'zh'
        ? '请先在设置中配置 AI API Key'
        : 'Please configure AI API Key in Settings first',
  );
  String get aiReadAccess =>
      _tr('aiReadAccess', lang == 'zh' ? '读取权限' : 'Read Access');
  String get aiReadAccessDesc => _tr(
    'aiReadAccessDesc',
    lang == 'zh' ? '允许 AI 读取文件信息和目录' : 'Allow AI to read files and directories',
  );
  String get aiWriteAccess =>
      _tr('aiWriteAccess', lang == 'zh' ? '写入权限' : 'Write Access');
  String get aiWriteAccessDesc => _tr(
    'aiWriteAccessDesc',
    lang == 'zh'
        ? '允许 AI 修改节点参数和自动应用管线'
        : 'Allow AI to modify node params and auto-apply pipelines',
  );
  String get aiAutoExecute =>
      _tr('aiAutoExecute', lang == 'zh' ? '自动执行工具' : 'Auto-execute Tools');
  String get aiAutoExecuteDesc => _tr(
    'aiAutoExecuteDesc',
    lang == 'zh'
        ? '允许 AI 自动执行工具（提问、检查、撤销等）'
        : 'Allow AI to auto-execute tools (ask, check, undo, etc.)',
  );
  String get aiAllowAsk => _tr(
    'aiAllowAsk',
    lang == 'zh' ? '允许 AI 询问用户' : 'Allow AI to ask the user',
  );
  String get aiAllowAskDesc => _tr(
    'aiAllowAskDesc',
    lang == 'zh'
        ? '开启后 AI 可在需要时通过选项向用户提问'
        : 'When on, AI can ask the user with clickable options when needed',
  );
  String get aiShowThinking =>
      _tr('aiShowThinking', lang == 'zh' ? '显示思考过程' : 'Show thinking');
  String get aiShowThinkingDesc => _tr(
    'aiShowThinkingDesc',
    lang == 'zh' ? '关闭后不展示模型的推理过程（如 DeepSeek-R1 / Claude thinking）' : "Hide the model's reasoning steps (e.g. DeepSeek-R1 / Claude thinking)",
  );
  String get aiAutoTitleLabel => _tr(
    'aiAutoTitleLabel',
    lang == 'zh' ? '自动生成会话标题' : 'Auto-generate session title',
  );
  String get aiAutoTitleDesc => _tr(
    'aiAutoTitleDesc',
    lang == 'zh' ? '对话后自动总结生成标题，显示在顶部 AI 按钮旁' : 'Auto-summarize the conversation into a title shown next to the AI button',
  );
  String get aiTitlePromptLabel => _tr(
    'aiTitlePromptLabel',
    lang == 'zh' ? '标题生成提示词（可改写）' : 'Title Prompt (editable)',
  );
  String get aiGraphModeLabel =>
      _tr('aiGraphModeLabel', lang == 'zh' ? '图生成模式' : 'Graph Mode');
  String get aiGraphModeRedo =>
      _tr('aiGraphModeRedo', lang == 'zh' ? '替换' : 'Replace');
  String get aiGraphModeModify =>
      _tr('aiGraphModeModify', lang == 'zh' ? '修改' : 'Modify');
  String get aiCustomPrompt =>
      _tr('aiCustomPrompt', lang == 'zh' ? '自定义系统提示词' : 'Custom System Prompt');
  String get aiCustomPromptHint => _tr(
    'aiCustomPromptHint',
    lang == 'zh'
        ? '在此输入额外的指令，会添加到默认提示词之前...'
        : 'Enter extra instructions prepended to the default prompt...',
  );
  String get aiPermissions =>
      _tr('aiPermissions', lang == 'zh' ? '权限' : 'Permissions');
  String get aiAdvanced => _tr('aiAdvanced', lang == 'zh' ? '高级' : 'Advanced');
  String get aiApproveModeLabel =>
      _tr('aiApproveModeLabel', lang == 'zh' ? '会话模式' : 'Session Mode');
  String get aiApproveModeAuto =>
      _tr('aiApproveModeAuto', lang == 'zh' ? '自动模式' : 'Auto');
  String get aiApproveModeAsk =>
      _tr('aiApproveModeAsk', lang == 'zh' ? '询问模式' : 'Ask');
  String get aiApproveModeDesc => _tr(
    'aiApproveModeDesc',
    lang == 'zh' ? '自动模式：AI 生成的图直接应用；询问模式：每次生成后由你确认' : 'Auto: apply AI graphs directly. Ask: confirm every generated graph before applying.',
  );
  String get aiAskSkipLabel => _tr(
    'aiAskSkipLabel',
    lang == 'zh'
        ? '询问模式下无需确认的操作'
        : 'Operations that skip confirmation in Ask mode',
  );
  // ── 移动端 AI 提供商 ──
  String get aiProviders =>
      _tr('aiProviders', lang == 'zh' ? '提供商' : 'Providers');
  String get aiNewProvider =>
      _tr('aiNewProvider', lang == 'zh' ? '添加提供商' : 'Add Provider');
  String get aiProviderCurrent =>
      _tr('aiProviderCurrent', lang == 'zh' ? '当前' : 'Current');
  String get aiProviderDetail =>
      _tr('aiProviderDetail', lang == 'zh' ? '提供商详情' : 'Provider Details');
  String get aiProviderUse =>
      _tr('aiProviderUse', lang == 'zh' ? '设为当前' : 'Set as current');
  String get aiProviderSaved =>
      _tr('aiProviderSaved', lang == 'zh' ? '提供商已保存' : 'Provider saved');
  String get aiProviderNeedName =>
      _tr('aiProviderNeedName', lang == 'zh' ? '配置名不能为空' : 'Name is required');
  String get aiProviderDeleted =>
      _tr('aiProviderDeleted', lang == 'zh' ? '提供商已删除' : 'Provider deleted');
  String get aiDeleteProviderConfirm => _tr(
    'aiDeleteProviderConfirm',
    lang == 'zh' ? '确定删除此提供商？' : 'Delete this provider?',
  );
  String get aiPreset => _tr(
    'aiPreset',
    lang == 'zh' ? '提供商预设（一键填充）' : 'Provider Preset (auto-fill)',
  );
  String get aiContextWindow => _tr(
    'aiContextWindow',
    lang == 'zh' ? '上下文窗口 (token)' : 'Context Window (tokens)',
  );
  String get aiMaxTokens =>
      _tr('aiMaxTokens', lang == 'zh' ? '最大输出 token' : 'Max Output Tokens');
  String get aiTemperature =>
      _tr('aiTemperature', lang == 'zh' ? '温度 (0-2)' : 'Temperature (0-2)');
  String get aiNoProviders =>
      _tr('aiNoProviders', lang == 'zh' ? '还没有提供商' : 'No providers yet');

  // ── 移动端 AI 提供商列表 / 搜索（2026-10 重构）──
  String get aiProvidersSubtitle => _tr(
    'aiProvidersSubtitle',
    lang == 'zh' ? '管理你的 AI 提供商' : 'Manage your AI providers',
  );
  String get aiProvidersSearchHint => _tr(
    'aiProvidersSearchHint',
    lang == 'zh' ? '搜索模型或提供商...' : 'Search models or providers...',
  );
  String aiSearchResultsCount(int n) => _tr(
    'aiSearchResultsCount',
    lang == 'zh' ? '搜索结果 ({n})' : 'Search results ({n})',
  ).replaceAll('{n}', '$n');
  String get aiSearching =>
      _tr('aiSearching', lang == 'zh' ? '正在搜索中...' : 'Searching...');
  String aiSearchingHint(String q) => _tr(
    'aiSearchingHint',
    lang == 'zh'
        ? '正在为您查找包含 {q} 的模型\n请稍候...'
        : 'Looking for models matching "{q}"\nPlease wait...',
  ).replaceAll('{q}', q);
  String get aiNoSearchResults =>
      _tr('aiNoSearchResults', lang == 'zh' ? '未找到相关结果' : 'No results found');
  String aiNoSearchResultsHint(String q) => _tr(
    'aiNoSearchResultsHint',
    lang == 'zh'
        ? '没有找到包含 “{q}” 的模型\n请尝试其他关键词'
        : 'No models match "{q}"\nTry another keyword',
  ).replaceAll('{q}', q);
  String get aiClearSearch =>
      _tr('aiClearSearch', lang == 'zh' ? '清空搜索' : 'Clear search');
  String get aiEnabledOnly =>
      _tr('aiEnabledOnly', lang == 'zh' ? '仅显示已启用' : 'Enabled only');
  String get aiFilter => _tr('aiFilter', lang == 'zh' ? '筛选' : 'Filter');
  String get aiEnabledStatus =>
      _tr('aiEnabledStatus', lang == 'zh' ? '已启用' : 'Enabled');
  String get aiDisabledStatus =>
      _tr('aiDisabledStatus', lang == 'zh' ? '已停用' : 'Disabled');
  String aiModelCount(int n) => _tr(
    'aiModelCount',
    lang == 'zh' ? '{n} 个模型' : '{n} ${n == 1 ? 'model' : 'models'}',
  ).replaceAll('{n}', '$n');
  String get aiShowAll => _tr('aiShowAll', lang == 'zh' ? '查看全部' : 'Show all');
  String get aiNoModels =>
      _tr('aiNoModels', lang == 'zh' ? '未添加模型' : 'No models yet');
  String get aiNoProvidersHint => _tr(
    'aiNoProvidersHint',
    lang == 'zh'
        ? '还没有提供商，添加一个开始使用 AI 助手'
        : 'No providers yet — add one to start using the AI assistant',
  );
  String get aiNoEnabledProviders => _tr(
    'aiNoEnabledProviders',
    lang == 'zh' ? '没有已启用的提供商' : 'No enabled providers',
  );
  String get aiNoEnabledProvidersHint => _tr(
    'aiNoEnabledProvidersHint',
    lang == 'zh'
        ? '关闭「仅显示已启用」筛选，或启用一个提供商'
        : 'Turn off the enabled-only filter or enable a provider',
  );
  String get aiAiDisabledHint => _tr(
    'aiAiDisabledHint',
    lang == 'zh'
        ? 'AI 助手已停用，提供商不会参与对话'
        : 'AI assistant is off — providers are not used in chats',
  );

  // ── 移动端 AI 提供商详情（2026-10 重构）──
  String get aiBasic => _tr('aiBasic', lang == 'zh' ? '基本' : 'Basic');
  String get aiModelsTab => _tr('aiModelsTab', lang == 'zh' ? '模型' : 'Models');
  String get aiBasicInfo =>
      _tr('aiBasicInfo', lang == 'zh' ? '基本信息' : 'Basic Info');
  String get aiConnection =>
      _tr('aiConnection', lang == 'zh' ? '连接' : 'Connection');
  String get aiManagement =>
      _tr('aiManagement', lang == 'zh' ? '管理' : 'Management');
  String get aiProviderName =>
      _tr('aiProviderName', lang == 'zh' ? '名称' : 'Name');
  String get aiProviderEnabled =>
      _tr('aiProviderEnabled', lang == 'zh' ? '是否启用' : 'Enabled');
  String get aiProviderEnabledDesc => _tr(
    'aiProviderEnabledDesc',
    lang == 'zh'
        ? '停用后不会用于 AI 请求'
        : 'Disabled providers are excluded from AI requests',
  );
  String get aiProviderFormat =>
      _tr('aiProviderFormat', lang == 'zh' ? '请求格式' : 'Request format');
  String get aiResponseApiDesc => _tr(
    'aiResponseApiDesc',
    lang == 'zh'
        ? '使用 /responses 端点而非 /chat/completions'
        : 'Use /responses instead of /chat/completions',
  );
  String get aiActivePath =>
      _tr('aiActivePath', lang == 'zh' ? '请求路径' : 'Request path');
  String get aiEffectiveRequest =>
      _tr('aiEffectiveRequest', lang == 'zh' ? '实际请求' : 'Effective request');

  // ── MCP 服务（2026-10 重构）──
  String get mcpService =>
      _tr('mcpService', lang == 'zh' ? 'MCP 服务' : 'MCP Server');
  String get mcpRunning => _tr('mcpRunning', lang == 'zh' ? '运行中' : 'Running');
  String get mcpStopped => _tr('mcpStopped', lang == 'zh' ? '已停止' : 'Stopped');
  String get mcpApply => _tr('mcpApply', lang == 'zh' ? '应用' : 'Apply');
  String get mcpBindHost =>
      _tr('mcpBindHost', lang == 'zh' ? '监听地址' : 'Bind host');
  String get mcpLanToken =>
      _tr('mcpLanToken', lang == 'zh' ? '局域网访问令牌' : 'LAN access token');
  String get mcpAllowWrite =>
      _tr('mcpAllowWrite', lang == 'zh' ? '允许 MCP 写入' : 'Allow MCP Write');
  String get mcpAllowWriteDesc => _tr(
    'mcpAllowWriteDesc',
    lang == 'zh' ? '关闭时仅可读取，修改操作会被拒绝' : 'When off, MCP is read-only',
  );
  String get mcpAllowFs => _tr(
    'mcpAllowFs',
    lang == 'zh' ? '允许 MCP 访问文件系统' : 'Allow MCP File Access',
  );
  String get mcpAllowFsDesc => _tr(
    'mcpAllowFsDesc',
    lang == 'zh'
        ? '允许列目录、读取文件信息和媒体探测；不需要时建议关闭'
        : 'Allows directory listing, file info and media probing',
  );
  String get mcpEnableDesc => _tr(
    'mcpEnableDesc',
    lang == 'zh'
        ? '启用后外部 AI 工具可通过 MCP 协议访问项目、队列与画布'
        : 'Let external AI tools access projects, queue and canvas over MCP',
  );
  String get mcpApplyHint => _tr(
    'mcpApplyHint',
    lang == 'zh'
        ? '改后点「应用」。设为 0.0.0.0 将暴露到局域网并启用访问令牌'
        : 'Click Apply. 0.0.0.0 exposes to LAN and enables token',
  );

  // ── 设置页分区与搜索 ──
  String get setSearchHint =>
      _tr('setSearchHint', lang == 'zh' ? '搜索设置...' : 'Search settings...');
  String get setNoMatch =>
      _tr('setNoMatch', lang == 'zh' ? '没有匹配的设置项' : 'No matching settings');
  String get setNoMatchHint => _tr(
    'setNoMatchHint',
    lang == 'zh' ? '换个关键词试试' : 'Try a different keyword',
  );
  String get setClearSearch =>
      _tr('setClearSearch', lang == 'zh' ? '清除搜索' : 'Clear search');
  String get secGeneral => _tr('secGeneral', lang == 'zh' ? '通用' : 'General');
  String get secAppearance =>
      _tr('secAppearance', lang == 'zh' ? '外观' : 'Appearance');
  String get secProcessing =>
      _tr('secProcessing', lang == 'zh' ? '处理' : 'Processing');
  String get secEditor => _tr('secEditor', lang == 'zh' ? '编辑器' : 'Editor');
  String get secAi => _tr('secAi', lang == 'zh' ? 'AI 与 MCP' : 'AI & MCP');
  String get secAdvanced =>
      _tr('secAdvanced', lang == 'zh' ? '高级' : 'Advanced');
  String get secAbout => _tr('secAbout', lang == 'zh' ? '关于' : 'About');
  String get cardTheme => _tr('cardTheme', lang == 'zh' ? '主题' : 'Theme');
  String get cardEditorMode =>
      _tr('cardEditorMode', lang == 'zh' ? '编辑模式' : 'Editor Mode');
  String get cardShortcuts =>
      _tr('cardShortcuts', lang == 'zh' ? '快捷键' : 'Shortcuts');
  String get cardAutosave =>
      _tr('cardAutosave', lang == 'zh' ? '自动保存' : 'Autosave');
  String get cardTasks => _tr('cardTasks', lang == 'zh' ? '任务' : 'Tasks');
  String get cardUpdate => _tr('cardUpdate', lang == 'zh' ? '更新' : 'Update');
  String get cardCache => _tr('cardCache', lang == 'zh' ? '缓存' : 'Cache');

  // ── 节点编辑器 · 逻辑门 & 控制流 ──
  String get importConfig =>
      _tr('importConfig', lang == 'zh' ? '加载配置' : 'Load Config');
}
