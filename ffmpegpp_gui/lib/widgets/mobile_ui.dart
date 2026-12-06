import 'dart:math' as math;

import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../platform/app_platform.dart';
import '../theme/app_control_style.dart';
import '../theme/app_interaction_motion.dart';
import '../theme/mobile_ui.dart';
import 'app_icon.dart';
import 'liquid_glass_fallback.dart' show MobileGlassFade;
import 'mobile_glass_pill.dart';
// 「左半 / 右半 + 操作溢出收纳」布局与 MobileSubPageTopBar 同源，共用唯一实现
import 'mobile_top_bar.dart';

export '../theme/mobile_ui.dart' show MobileUi;
export 'mobile_top_bar.dart' show MobileActionGroupBreak;

/// ═══════════════════════════════════════════════════════════════════════════
/// 移动端统一组件层（以「主界面」lib/pages/project_page.dart 为基准）
///
/// 这里提供主界面已被认可的顶栏 / 搜索 / 分段控件的唯一实现，替代此前
/// 各页面各写一份导致的规格漂移。尺寸令牌见 theme/mobile_ui.dart。
/// ═══════════════════════════════════════════════════════════════════════════

/// Settles an active fade immediately when reduced motion is enabled, including
/// when its target opacity stays unchanged. Keep the child mounted throughout.
class _MobileBarFade extends ImplicitlyAnimatedWidget {
  const _MobileBarFade({
    super.key,
    required this.opacity,
    required super.duration,
    required this.child,
    this.foreground = false,
  }) : super(curve: Curves.easeOutCubic);

  final double opacity;
  final Widget child;
  final bool foreground;

  @override
  AnimatedWidgetBaseState<_MobileBarFade> createState() =>
      _MobileBarFadeState();
}

class _MobileBarFadeState extends AnimatedWidgetBaseState<_MobileBarFade> {
  Tween<double>? _opacity;

  @override
  void forEachTween(TweenVisitor<dynamic> visitor) {
    _opacity = visitor(
      _opacity,
      widget.opacity,
      (value) => Tween<double>(begin: value as double),
    ) as Tween<double>?;
  }

  @override
  void didUpdateWidget(_MobileBarFade oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.duration == Duration.zero && controller.isAnimating) {
      controller.value = 1;
    }
  }

  @override
  Widget build(BuildContext context) {
    final opacity = _opacity!.evaluate(animation);
    // A field and glyphs are foreground content. Only actual glass surfaces
    // consume MobileGlassFade; they must stay outside opacity saveLayers.
    return widget.foreground
        ? Opacity(opacity: opacity, child: widget.child)
        : MobileGlassFade(
            key: const ValueKey('mobile_top_bar_normal_fade'),
            opacity: opacity,
            child: widget.child,
          );
  }
}

/// ═══════════════════════════════════════════════════════════════════════════
/// 主 Tab 页统一顶栏 —— 主界面（项目页）顶栏的唯一实现。
///
/// 搜索圆钮保持 44 × 44；展开时同一玻璃表面向左延展并移动到顶栏中央，
/// 标题与其它操作渐隐。首次展开后保留输入实例，隐藏时排除焦点与语义。
///
/// [searchChild] 为 null 时不启用搜索层（如配置库、队列页）。
/// ═══════════════════════════════════════════════════════════════════════════
class MobilePillTopBar extends StatefulWidget {
  /// 左标题药丸内容（文字 / 多选计数行等）
  final Widget title;

  /// 右操作药丸内容，通常是若干 [MobileGlassPillAction]
  final List<Widget> actions;

  /// 是否处于搜索态（仅当 [searchChild] 非空时生效）
  final bool searching;

  /// 搜索药丸内容（一般为 [MobileSearchPill]）
  final Widget? searchChild;

  /// 是否允许把放不下的操作收进「…」（默认 true）。
  /// 配置库传 false：3 个固定操作直接 inline 展示，不再折叠。
  final bool collapseActions;

  const MobilePillTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.searching = false,
    this.searchChild,
    this.collapseActions = true,
  });

  @override
  State<MobilePillTopBar> createState() => _MobilePillTopBarState();
}

class _MobilePillTopBarState extends State<MobilePillTopBar> {
  static const double _searchPadding = 12;
  bool _searchActivated = false;
  FocusNode? _previousFocus;
  final _normalBarKey = GlobalKey();
  final _stackKey = GlobalKey();
  bool _originCapturePending = false;
  double _searchOriginEnd = 0;
  double _searchOriginWidth = MobileUi.pillHeight;

  // Measure only the settled normal bar after layout, never on animation ticks.
  // This also covers a search action inside the project's multi-action group.
  void _captureSearchOriginAfterLayout() {
    if (_originCapturePending) return;
    _originCapturePending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _originCapturePending = false;
      if (!mounted || _searchOpen) return;
      final stack = _stackKey.currentContext?.findRenderObject();
      if (stack is! RenderBox || !stack.hasSize) return;
      var found = false;
      void visit(Element element) {
        if (found) return;
        final action = element.widget;
        if (action is MobileGlassPillAction && action.icon == Icons.search) {
          final box = element.findRenderObject();
          if (box is RenderBox && box.hasSize && box.size.width > 0) {
            final rect = MatrixUtils.transformRect(
              box.getTransformTo(stack),
              Offset.zero & box.size,
            );
            _searchOriginWidth = rect.width;
            _searchOriginEnd = Directionality.of(context) == TextDirection.ltr
                ? stack.size.width - rect.right
                : rect.left;
            found = true;
            return;
          }
        }
        element.visitChildren(visit);
      }

      _normalBarKey.currentContext?.visitChildElements(visit);
    });
  }

  bool get _searchOpen => widget.searchChild != null && widget.searching;

  @override
  void initState() {
    super.initState();
    _searchActivated = _searchOpen;
  }

  @override
  void didUpdateWidget(MobilePillTopBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final wasOpen = oldWidget.searchChild != null && oldWidget.searching;
    if (_searchOpen && !wasOpen) {
      _searchActivated = true;
      _previousFocus = FocusManager.instance.primaryFocus;
    } else if (!_searchOpen && wasOpen) {
      final previous = _previousFocus;
      _previousFocus = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            !_searchOpen &&
            previous?.context != null &&
            previous!.canRequestFocus) {
          previous.requestFocus();
        }
      });
    }
    if (widget.searchChild == null) _searchActivated = false;
  }

  @override
  Widget build(BuildContext context) {
    final height = MobileUi.pillHeightOf(context);
    final safe = MediaQuery.paddingOf(context);
    final search = widget.searchChild;
    final searchOpen = _searchOpen;
    final reduced = AppInteractionMotion.reduceMotionOf(context);
    final duration = reduced
        ? Duration.zero
        : AppInteractionMotion.stateDuration;
    final singleAction = widget.actions.length == 1
        ? widget.actions.single
        : null;
    final standaloneSearch =
        search != null &&
        singleAction is MobileGlassPillAction &&
        singleAction.icon == Icons.search;
    final normal = Padding(
      key: _normalBarKey,
      padding: EdgeInsetsDirectional.only(
        end: standaloneSearch ? MobileUi.pillHeight + MobileUi.pillGap : 0,
      ),
      child: SizedBox(
        height: height,
        child: MobilePillBarLayout(
          titlePill: MobileGlassPill(
            radius: height / 2,
            height: height,
            padding: const EdgeInsets.symmetric(
              horizontal: MobileUi.titlePillPadH,
            ),
            pressable: true,
            child: DefaultTextStyle.merge(
              style: MobileUi.titleStyle(context),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: widget.title,
            ),
          ),
          actions: standaloneSearch ? const [] : widget.actions,
          forceCollapsed: searchOpen,
          collapseActions: widget.collapseActions,
        ),
      ),
    );
    return Padding(
      padding: EdgeInsets.fromLTRB(
        safe.left + MobileUi.barInsetH,
        safe.top + MobileUi.barInsetTop,
        safe.right + MobileUi.barInsetH,
        MobileUi.barInsetBottom,
      ),
      child: search == null
          ? normal
          : LayoutBuilder(
              builder: (context, constraints) {
                final availableWidth = math.min(
                  constraints.maxWidth,
                  math.max(
                    0.0,
                    MediaQuery.sizeOf(context).width -
                        safe.horizontal -
                        MobileUi.barInsetH * 2,
                  ),
                );
                final contentWidth = search is MobileSearchPill
                    ? search.width
                    : MobileUi.searchPillWidth;
                final expandedWidth = math.min(
                  availableWidth,
                  math.max(
                    MobileUi.pillHeight,
                    contentWidth + _searchPadding * 2,
                  ),
                );
                if (!searchOpen && !standaloneSearch) {
                  _captureSearchOriginAfterLayout();
                }
                final collapsedWidth = math.min(
                  standaloneSearch ? MobileUi.pillHeight : _searchOriginWidth,
                  availableWidth,
                );
                final collapsedEnd = standaloneSearch
                    ? 0.0
                    : _searchOriginEnd.clamp(
                        0.0,
                        availableWidth - collapsedWidth,
                      );
                // Cache this subtree while geometry ticks. Neither the field nor its
                // material is replaced on close, resize, or interrupted transitions.
                final searchSurface = MobileGlassPill(
                  key: const ValueKey('mobile_search_surface'),
                  radius: height / 2,
                  height: height,
                  padding: EdgeInsets.zero,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ExcludeFocus(
                        excluding: searchOpen,
                        child: ExcludeSemantics(
                          excluding: searchOpen,
                          child: IgnorePointer(
                            ignoring: searchOpen,
                            child: _MobileBarFade(
                              key: const ValueKey(
                                'mobile_search_collapsed_icon',
                              ),
                              foreground: true,
                              opacity: searchOpen ? 0 : 1,
                              duration: duration,
                              child: Center(
                                child: standaloneSearch
                                    ? singleAction
                                    : AppIcon(
                                        Icons.search,
                                        size: MobileUi.actionIconSize,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSurface,
                                      ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      ExcludeFocus(
                        excluding: !searchOpen,
                        child: ExcludeSemantics(
                          excluding: !searchOpen,
                          child: IgnorePointer(
                            ignoring: !searchOpen,
                            child: ClipRect(
                              child: OverflowBox(
                                alignment: AlignmentDirectional.centerEnd,
                                minWidth: expandedWidth,
                                maxWidth: expandedWidth,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: _searchPadding,
                                  ),
                                  child: _MobileBarFade(
                                    key: const ValueKey(
                                      'mobile_search_content',
                                    ),
                                    foreground: true,
                                    opacity: searchOpen ? 1 : 0,
                                    duration: duration,
                                    child: _MobileSearchActivity(
                                      active: searchOpen,
                                      child: _searchActivated
                                          ? search
                                          : const SizedBox.shrink(),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
                return Align(
                  alignment: Alignment.topCenter,
                  heightFactor: 1,
                  child: SizedBox(
                    width: availableWidth,
                    child: Stack(
                      key: _stackKey,
                      clipBehavior: Clip.none,
                      children: [
                        ExcludeFocus(
                          excluding: searchOpen,
                          child: ExcludeSemantics(
                            excluding: searchOpen,
                            child: IgnorePointer(
                              ignoring: searchOpen,
                              child: _MobileBarFade(
                                key: const ValueKey('mobile_top_bar_normal'),
                                opacity: searchOpen ? 0 : 1,
                                duration: duration,
                                child: normal,
                              ),
                            ),
                          ),
                        ),
                        AppInteractionTransition(
                          value: searchOpen ? 1 : 0,
                          spring: AppInteractionMotion.searchSpring,
                          child: searchSurface,
                          builder: (context, value, child) {
                            final progress = value.clamp(0.0, 1.0);
                            return PositionedDirectional(
                              key: const ValueKey('mobile_search_position'),
                              top: 0,
                              end:
                                  collapsedEnd +
                                  ((availableWidth - expandedWidth) / 2 -
                                          collapsedEnd) *
                                      progress,
                              width:
                                  collapsedWidth +
                                  (expandedWidth - collapsedWidth) * progress,
                              height: height,
                              child: Offstage(
                                offstage:
                                    !standaloneSearch &&
                                    !searchOpen &&
                                    progress <= 0.0001,
                                child: child!,
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

class _MobileSearchActivity extends InheritedWidget {
  const _MobileSearchActivity({required this.active, required super.child});
  final bool active;

  @override
  bool updateShouldNotify(_MobileSearchActivity oldWidget) =>
      active != oldWidget.active;
}

/// ═══════════════════════════════════════════════════════════════════════════
/// 统一搜索药丸内容 —— 主界面与设置页此前各写一份（含 6 个 border 的清零），
/// 这里收敛为唯一实现：[MobilePillTopBar.searchChild] 传它即可。
///
/// 默认宽度 [MobileUi.searchPillWidth]，窄屏按可用空间收缩；输入框不带 Material 边框，
/// 液态玻璃药丸就是容器。
/// ═══════════════════════════════════════════════════════════════════════════
class MobileSearchPill extends StatefulWidget {
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String>? onChanged;
  final VoidCallback onClose;
  final double width;

  const MobileSearchPill({
    super.key,
    this.controller,
    this.focusNode,
    required this.hint,
    this.onChanged,
    required this.onClose,
    this.width = MobileUi.searchPillWidth,
  });

  @override
  State<MobileSearchPill> createState() => _MobileSearchPillState();
}

class _MobileSearchPillState extends State<MobileSearchPill> {
  final _localFocus = FocusNode(debugLabel: 'Mobile search');
  FocusNode get _fieldFocus => widget.focusNode ?? _localFocus;

  bool _active = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active =
        context
            .dependOnInheritedWidgetOfExactType<_MobileSearchActivity>()
            ?.active ??
        true;
    if (active && !_active) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _active && _fieldFocus.canRequestFocus) {
          _fieldFocus.requestFocus();
        }
      });
    }
    _active = active;
  }

  @override
  void dispose() {
    _localFocus.dispose();
    super.dispose();
  }

  void _close() {
    _fieldFocus.unfocus();
    widget.onClose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Focus(
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.escape) {
          _close();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SizedBox(
        width: math.min(
          widget.width,
          math.max(
            0.0,
            MediaQuery.sizeOf(context).width - MobileUi.barInsetH * 2,
          ),
        ),
        height: MobileUi.pillHeightOf(context),
        child: Row(
          children: [
            AppIcon(Icons.search, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: widget.controller,
                focusNode: _fieldFocus,
                style: TextStyle(fontSize: 14, color: scheme.onSurface),
                cursorColor: scheme.onSurfaceVariant,
                textAlignVertical: TextAlignVertical.center,
                decoration: InputDecoration(
                  // The pill owns its height. Inheriting a form field minimum
                  // here moves collapsed text away from the row center.
                  constraints: const BoxConstraints(minHeight: 0),
                  hintText: widget.hint,
                  hintStyle: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 14,
                  ),
                  // filled 必须显式关掉：全局 InputDecorationTheme 是 filled: true +
                  // fillColor(surfaceContainerHighest/80)，这里不写 filled 就会继承它，
                  // 于是药丸内部多出一块暗色圆角矩形 —— 即用户反馈的
                  // 「设置与主界面的搜索框内怎么有个暗色的矩形」。
                  // 搜索框的容器是液态玻璃药丸本身，不需要任何填充。
                  filled: false,
                  // 显式清掉所有状态下的主题色边框：液态玻璃药丸本身就是容器，
                  // 不再让 Material3 给一个 primary 色的下划线 / 轮廓。
                  border: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  disabledBorder: InputBorder.none,
                  errorBorder: InputBorder.none,
                  focusedErrorBorder: InputBorder.none,
                  isCollapsed: true,
                  contentPadding: EdgeInsets.zero,
                ),
                onChanged: widget.onChanged,
              ),
            ),
            MobileGlassPillAction(
              icon: Icons.close,
              tooltip: MaterialLocalizations.of(context).cancelButtonLabel,
              color: scheme.onSurfaceVariant,
              onTap: _close,
            ),
          ],
        ),
      ),
    );
  }
}

/// 分段药丸条目。
class MobilePillTab {
  /// 可选前置图标
  final IconData? icon;

  /// 主标签
  final String label;

  /// 可选数量角标（如「节点编辑器 12」）
  final String? badge;

  const MobilePillTab(this.label, {this.icon, this.badge});
}

/// ═══════════════════════════════════════════════════════════════════════════
/// 统一分段控件（顶部标签 / 过滤器）—— 玻璃药丸外壳 + 主题色滑动指示器。
///
/// 替换此前各页自绘的分段控件：
/// * 配置库「节点编辑器 / 快捷配置」自绘 Container + AnimatedPositioned；
/// * 日志页用 Material [FilterChip]（与应用药丸语言完全脱节）。
///
/// 等宽排布，选中项由可中断弹簧胶囊承载，文字同步过渡；外壳跟随
/// 「顶部药丸样式」（pillStyle 四值）。
/// ═══════════════════════════════════════════════════════════════════════════
class MobileSegmentedPills extends StatelessWidget {
  final List<MobilePillTab> tabs;
  final int selectedIndex;
  final ValueChanged<int> onSelected;
  final double radius;
  final EdgeInsetsGeometry margin;

  const MobileSegmentedPills({
    super.key,
    required this.tabs,
    required this.selectedIndex,
    required this.onSelected,
    this.radius = 24,
    this.margin = const EdgeInsets.fromLTRB(
      MobileUi.pagePaddingH,
      12,
      MobileUi.pagePaddingH,
      6,
    ),
  });

  @override
  Widget build(BuildContext context) {
    if (tabs.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    final index = selectedIndex.clamp(0, tabs.length - 1);
    final controlHeight = isMobilePlatform
        ? math.max(44.0, MediaQuery.textScalerOf(context).scale(32))
        : 32.0;
    return Padding(
      padding: margin,
      child: MobileGlassPill(
        radius: radius,
        padding: const EdgeInsets.all(4),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final itemWidth = constraints.maxWidth / tabs.length;
            return SizedBox(
              height: controlHeight,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  AppInteractionTransition(
                    value: index.toDouble(),
                    spring: AppInteractionMotion.selectionSpring,
                    child: IgnorePointer(
                      child: AppControlSurface(
                        key: const ValueKey('mobile_segmented_indicator'),
                        selected: true,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                    builder: (context, position, child) =>
                        PositionedDirectional(
                          top: 0,
                          bottom: 0,
                          start:
                              position.clamp(0.0, tabs.length - 1.0) *
                              itemWidth,
                          width: itemWidth,
                          child: child!,
                        ),
                  ),
                  Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: Semantics(
                            key: ValueKey('mobile_segmented_tab_$i'),
                            container: true,
                            button: true,
                            selected: i == index,
                            label: tabs[i].badge == null
                                ? tabs[i].label
                                : '${tabs[i].label}, ${tabs[i].badge}',
                            onTap: () => onSelected(i),
                            excludeSemantics: true,
                            child: AppControl(
                              onTap: () => onSelected(i),
                              pressMotion: true,
                              pressedScale: 0.97,
                              excludeFromSemantics: true,
                              borderRadius: BorderRadius.circular(20),
                              child: SizedBox(
                                height: controlHeight,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: AppInteractionTransition(
                                    value: i == index ? 1 : 0,
                                    duration:
                                        AppInteractionMotion.stateDuration,
                                    builder: (context, value, child) {
                                      final selected = value.clamp(0.0, 1.0);
                                      final foreground = Color.lerp(
                                        scheme.onSurfaceVariant,
                                        scheme.primary,
                                        selected,
                                      )!;
                                      return Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          if (tabs[i].icon != null) ...[
                                            AppIcon(
                                              tabs[i].icon,
                                              size: 15,
                                              color: foreground,
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                          Flexible(
                                            child: Text(
                                              tabs[i].label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 13,
                                                fontWeight: FontWeight.lerp(
                                                  FontWeight.w500,
                                                  FontWeight.w600,
                                                  selected,
                                                ),
                                                color: foreground,
                                              ),
                                            ),
                                          ),
                                          if (tabs[i].badge != null) ...[
                                            const SizedBox(width: 5),
                                            Flexible(
                                              child: Text(
                                                tabs[i].badge!,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: foreground,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
