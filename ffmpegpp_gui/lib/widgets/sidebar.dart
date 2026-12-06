import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme/app_strings.dart';
import 'glass_panel.dart';
import 'mobile_bottom_nav.dart'
    show settingsNavDestination, pluginsNavDestination;
import 'selection_highlight.dart';
import 'tabler_icon.dart';

class Sidebar extends StatefulWidget {
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  const Sidebar({
    super.key,
    required this.selectedIndex,
    required this.onSelected,
  });

  @override
  State<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends State<Sidebar> {
  static const _expandedWidth = 190.0;
  static const _collapsedWidth = 72.0;
  static const _anim = Duration(milliseconds: 260);
  static const _curve = Curves.easeInOutCubic;

  bool _collapsed = false;
  // 遮罩拖动：拖动中的临时 top 偏移（null = 未拖动）。
  // 用 ValueNotifier 而非 State 字段 —— 拖动期间 onVerticalDragUpdate 以
  // 60–120Hz 触发，走 setState 会重建整个 GlassPanel（含 BackdropFilter 离屏
  // 模糊层），代价高昂；改为只让遮罩的 AnimatedPositioned 订阅。
  final ValueNotifier<double?> _maskDragTop = ValueNotifier<double?>(null);

  @override
  void dispose() {
    _maskDragTop.dispose();
    super.dispose();
  }

  void _toggle() => setState(() => _collapsed = !_collapsed);

  /// 遮罩拖动结束：吸附到最近的导航项并跳转。
  void _endMaskDrag(List<(int, TablerGlyph, String)> items, double dragTop) {
    final idx = ((dragTop + _itemH / 2) / _itemH).floor().clamp(
      0,
      items.length - 1,
    );
    final destination = items[idx].$1;
    _maskDragTop.value = null;
    if (destination != widget.selectedIndex) {
      widget.onSelected(destination);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : _anim;
    final selectionStyle = context.select<AppState, String>(
      (state) => state.config.selectionIndicatorStyle,
    );
    final themedSelection =
        !const {'liquid', 'blur', 'outline'}.contains(selectionStyle) &&
        !MediaQuery.highContrastOf(context);
    final lang = context.select<AppState, String>((s) => s.config.language);
    final s = AppStrings.of(lang);
    // 菜单样式（跟随主题 / 液态玻璃 / 模糊 / 灰色）——设置→外观→菜单样式
    final menuStyle = context.select<AppState, String>(
      (st) => st.config.menuStyle,
    );
    final clr = scheme.onSurfaceVariant;

    final showLogs = context.select<AppState, bool>(
      (state) => state.config.debugMode || state.config.veryVerboseLogs,
    );
    final pluginsEnabled = context.select<AppState, bool>(
      (state) => state.config.pluginsEnabled,
    );
    final items = <(int, TablerGlyph, String)>[
      (0, TablerGlyph.movie, s.navProjects),
      (1, TablerGlyph.listDetails, s.navQueue),
      (2, TablerGlyph.folders, lang == 'zh' ? '配置库' : 'Configs'),
      (settingsNavDestination, TablerGlyph.settings, s.navSettings),
      if (showLogs) (4, TablerGlyph.fileText, lang == 'zh' ? '日志' : 'Logs'),
      if (pluginsEnabled)
        (pluginsNavDestination, TablerGlyph.layersIntersect, s.navPlugins),
    ];
    final selectedItem = items.indexWhere(
      (item) => item.$1 == widget.selectedIndex,
    );
    final selectedPosition = selectedItem < 0
        ? items.indexWhere((item) => item.$1 == settingsNavDestination)
        : selectedItem;

    // Optional destinations keep their IDs when another entry is hidden.
    if (selectedItem < 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onSelected(settingsNavDestination);
      });
    }

    return AnimatedContainer(
      duration: duration,
      curve: _curve,
      width: _collapsed ? _collapsedWidth : _expandedWidth,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Solid menu surfaces may cache their background. Keep the live
          // selection backdrop outside that boundary so it samples fresh pixels.
          GlassPanel.floating(
            radius: 20,
            style: menuStyle,
            blur: 12,
            child: const SizedBox.expand(),
          ),
          Material(
            color: Colors.transparent,
            child: DefaultTextStyle(
              style: TextStyle(
                color: clr,
                fontFamily: theme.textTheme.bodyMedium?.fontFamily,
              ),
              // 宽度是动画过渡的，中途会短暂窄于展开态内容的理想宽度；
              // ClipRect + 下面各处的 Flexible/ellipsis 保证这期间不会抛 overflow。
              child: ClipRect(
                child: Column(
                  children: [
                    _header(scheme, s),
                    Divider(
                      color: scheme.outlineVariant.withAlpha(80),
                      height: 1,
                    ),
                    const SizedBox(height: 8),
                    // 导航项：底部滑动遮罩按像素精确定位（从选中项滑到新选中项）
                    Stack(
                      children: [
                        // 滑动遮罩：默认随选中项动画滑动；按住可拖动，松开吸附到最近项并跳转。
                        // 仅此子树订阅 _maskDragTop，拖动时不重建整个 GlassPanel。
                        ValueListenableBuilder<double?>(
                          valueListenable: _maskDragTop,
                          child: const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: SelectionHighlight(
                              key: ValueKey('sidebar_selection'),
                            ),
                          ),
                          builder: (context, maskDragTop, highlight) =>
                              AnimatedPositioned(
                                key: const ValueKey(
                                  'sidebar_selection_position',
                                ),
                                duration: maskDragTop == null
                                    ? duration
                                    : Duration.zero,
                                curve: _curve,
                                top:
                                    (maskDragTop ??
                                            (selectedPosition.clamp(
                                                  0,
                                                  items.length - 1,
                                                )).toDouble() *
                                                _itemH)
                                        .clamp(
                                          0.0,
                                          ((items.length - 1) * _itemH)
                                              .toDouble(),
                                        ),
                                left: 0,
                                right: 0,
                                height: _itemH,
                                // 遮罩保留边距：与侧边栏左右边缘留 8px 缝隙（不贴合），
                                // 同时比 150 内容区宽，图标/文字四周各留 ~12px 间距
                                child: highlight!,
                              ),
                        ),
                        Column(
                          children: [
                            for (var i = 0; i < items.length; i++)
                              _navItem(
                                scheme,
                                clr,
                                items[i],
                                themedSelection: themedSelection,
                              ),
                          ],
                        ),
                        // 拖动层：覆盖整个导航区域，捕获垂直拖动（遮罩跟随鼠标）；
                        // 点击仍由下方 nav item 的 InkWell 处理（手势竞技场自动区分 tap/drag）。
                        Positioned.fill(
                          child: GestureDetector(
                            behavior: HitTestBehavior.translucent,
                            onVerticalDragStart: (d) {
                              _maskDragTop.value =
                                  (selectedPosition.clamp(
                                        0,
                                        items.length - 1,
                                      )).toDouble() *
                                      _itemH +
                                  d.localPosition.dy.clamp(0.0, _itemH);
                            },
                            onVerticalDragUpdate: (d) {
                              _maskDragTop.value =
                                  (_maskDragTop.value ?? 0) + d.delta.dy;
                            },
                            onVerticalDragEnd: (_) {
                              final t = _maskDragTop.value;
                              if (t != null) _endMaskDrag(items, t);
                            },
                            onVerticalDragCancel: () =>
                                _maskDragTop.value = null,
                          ),
                        ),
                      ],
                    ),
                    const Spacer(),
                    _status(scheme, clr, s, lang),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 顶部品牌区，整行可点击用于折叠/展开
  Widget _header(ColorScheme scheme, AppStrings s) {
    return Tooltip(
      message: _collapsed ? s.navExpand : s.navCollapse,
      waitDuration: const Duration(milliseconds: 200),
      child: InkWell(
        onTap: _toggle,
        // LayoutBuilder 依据动画中的实际宽度决定是否显示文字：
        // 宽度不足 90px 时只显示图标（收起过渡期不溢出，不再出现红底白字）
        child: LayoutBuilder(
          builder: (ctx, cons) {
            final showText = cons.maxWidth > 90;
            return Padding(
              padding: EdgeInsets.fromLTRB(
                showText ? 16 : 8,
                20,
                showText ? 12 : 8,
                16,
              ),
              child: Row(
                mainAxisAlignment: showText
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.asset(
                      'rele/icon.png',
                      width: 28,
                      height: 28,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => Icon(
                        Icons.play_circle_fill,
                        color: scheme.primary,
                        size: 28,
                      ),
                    ),
                  ),
                  if (showText) ...[
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'FFmpeg++',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 16,
                          color: scheme.primary,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  // 每个导航项的高度（图标 20 + 上下 padding 10*2 = 40），遮罩与之严格等高
  static const double _itemH = 40;

  Widget _navItem(
    ColorScheme scheme,
    Color clr,
    (int, TablerGlyph, String) item, {
    required bool themedSelection,
  }) {
    final destination = item.$1;
    final sel = destination == widget.selectedIndex;
    final icon = TablerIcon(
      item.$2,
      size: 20,
      color: sel ? (themedSelection ? scheme.primary : scheme.onSurface) : clr,
    );
    // 选中态只由滑动遮罩表达；图标/文字瞬时变色（无多余动画，避免卡顿与尺寸不一致）
    // 固定宽度内容（图标 + 固定间距 + 文字），所有项图标/文字首字对齐，
    // 整个单元在导航项内水平居中，遮罩固定宽度与其一致。
    // LayoutBuilder 依据动画实际宽度显示文字，避免过渡期固定宽内容溢出
    return Semantics(
      key: ValueKey('sidebar_nav_$destination'),
      selected: sel,
      button: true,
      child: SizedBox(
        height: _itemH,
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            // The single moving highlight owns selection; ink only adds
            // transient hover and keyboard focus feedback.
            splashFactory: NoSplash.splashFactory,
            splashColor: Colors.transparent,
            highlightColor: Colors.transparent,
            overlayColor: WidgetStateProperty.resolveWith<Color?>((states) {
              if (states.contains(WidgetState.pressed)) {
                return Colors.transparent;
              }
              return null;
            }),
            onTap: () => widget.onSelected(destination),
            child: LayoutBuilder(
              builder: (ctx, cons) {
                final showText = cons.maxWidth > 90;
                // 首字对齐优先：固定内容宽 150，图标固定在最左侧起点，
                // 文字用 Expanded 强制撑满剩余（无论文字长短，图标/文字首字恒对齐）
                final contentW = showText ? 150.0 : 48.0;
                final row = Center(
                  child: SizedBox(
                    width: contentW.clamp(0.0, cons.maxWidth),
                    height: _itemH,
                    child: showText
                        ? Row(
                            mainAxisAlignment: MainAxisAlignment.start,
                            children: [
                              icon,
                              const SizedBox(width: 12),
                              // Expanded 撑满：文字长短不影响图标起点
                              Expanded(
                                child: Text(
                                  item.$3,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: sel
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: sel
                                        ? (themedSelection
                                              ? scheme.onSecondaryContainer
                                              : scheme.onSurface)
                                        : clr,
                                  ),
                                ),
                              ),
                            ],
                          )
                        // 收起态：仅图标，水平居中
                        : Center(child: icon),
                  ),
                );
                // 收起（无文字）时用 tooltip 补上名称
                return !showText
                    ? Tooltip(
                        message: item.$3,
                        waitDuration: const Duration(milliseconds: 200),
                        child: row,
                      )
                    : row;
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _status(ColorScheme scheme, Color clr, AppStrings s, String lang) {
    final running = context.select<AppState, bool>(
      (s) => s.pythonProcess.isRunning,
    );
    final label = running
        ? s.backendConnected
        : (lang == 'zh' ? '后端已断开' : 'Backend disconnected');
    final dot = Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: running ? scheme.primary : scheme.error,
      ),
    );

    // LayoutBuilder 依据动画实际宽度决定是否显示文字，避免过渡期溢出
    return LayoutBuilder(
      builder: (ctx, cons) {
        final showText = cons.maxWidth > 90;
        return Padding(
          padding: EdgeInsets.all(showText ? 16 : 10),
          child: _maybeTooltip(
            // 展开时文字就在旁边，不需要 tooltip（空 message 会弹出一个空气泡）
            !showText ? label : null,
            Container(
              padding: EdgeInsets.symmetric(
                horizontal: showText ? 12 : 8,
                vertical: 12,
              ),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: scheme.surfaceContainerHighest.withAlpha(140),
              ),
              child: Row(
                mainAxisAlignment: showText
                    ? MainAxisAlignment.start
                    : MainAxisAlignment.center,
                children: [
                  dot,
                  if (showText) ...[
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: clr),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// message 为 null 时不套 Tooltip —— 空字符串会弹出一个空气泡。
  static Widget _maybeTooltip(String? message, Widget child) => message == null
      ? child
      : Tooltip(
          message: message,
          waitDuration: const Duration(milliseconds: 200),
          child: child,
        );
}
