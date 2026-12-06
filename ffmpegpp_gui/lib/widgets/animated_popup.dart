import 'dart:math' as math;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_control_style.dart';
import 'liquid_glass_fallback.dart';
import 'option_menu_bar.dart' show optionMenuPanel;

/// 弹出菜单的统一宽度约束。
///
/// 为什么需要：`showMenu` / `PopupMenuButton` 默认按「最长条目内容」撑开宽度。
/// 节点类型菜单的条目是「色块图标 + 中英标签 + 媒体标签」，在桌面端会把菜单
/// 拉到数百像素宽（用户反馈「PC 端菜单选项宽度极大」）。这里给出与主题
/// popupMenuTheme 一致的显式约束，供各调用点直接复用。
const BoxConstraints kPopupMenuConstraints = BoxConstraints(
  minWidth: 168,
  maxWidth: 280,
);

/// 移动端菜单更窄（屏幕宽度有限，过宽会遮住画布）。
const BoxConstraints kPopupMenuConstraintsMobile = BoxConstraints(
  minWidth: 132,
  maxWidth: 200,
);

/// 按平台选择菜单宽度约束。
BoxConstraints popupConstraints() =>
    isMobilePlatform ? kPopupMenuConstraintsMobile : kPopupMenuConstraints;

/// 带淡入 + 轻微缩放动画的弹出菜单。
///
/// `showMenu` 自带的过渡在本项目的玻璃主题下几乎看不出来（用户反馈「部分菜单
/// 选项展开无动画」）。这里用一条自定义 `PopupRoute` 接管：
/// - 150ms 淡入 + 0.96→1.0 缩放，锚点在菜单靠近点击位置的角上；
/// - 关闭 120ms 反向播放；
/// - 统一圆角、宽度约束与主题背景，和 DropdownMenu 的观感保持一致。
///
/// 用法与 `showMenu` 基本一致：给 `position`（相对屏幕的点击位置）和 `items`，
/// 返回被选中项的值；点击遮罩返回 null。
Future<T?> showAnimatedMenu<T>({
  required BuildContext context,
  required Offset position,
  required List<AnimatedMenuEntry<T>> items,
  BoxConstraints? constraints,

  /// 期望的固定宽度（null = 按内容自适应）。
  ///
  /// 条目多（如「全部元素」29 项）时，`IntrinsicWidth` 会对每个子项各做一次
  /// 固有尺寸测量，弹出前要先等一整趟测量 —— 表现为「点一下卡一下」。
  /// 调用点已知期望宽度时传进来即跳过该测量。
  double? width,
}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final screen = overlay?.size ?? MediaQuery.sizeOf(context);
  return Navigator.of(context).push(
    _AnimatedMenuRoute<T>(
      position: position,
      screenSize: screen,
      items: items,
      constraints: constraints ?? popupConstraints(),
      width: width,
      capturedThemes: InheritedTheme.capture(
        from: context,
        to: Navigator.of(context).context,
      ),
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      reduceMotion:
          MediaQuery.disableAnimationsOf(context) ||
          GlassAccessibilityData.of(context).reduceMotion,
    ),
  );
}

/// 菜单条目。[value] 为 null 时表示不可选（分隔线 / 分组标题 / 自定义行）。
class AnimatedMenuEntry<T> {
  /// 选中后返回的值；null = 该行不可选中。
  final T? value;

  /// 行内容。
  final Widget child;

  /// 是否为分隔线（此时忽略 child）。
  final bool isDivider;

  /// 条目最小高度；长文可自然增高（分隔线固定 9）。
  final double height;

  /// 自定义点击行为；提供时点击不返回 value，由回调自行处理
  /// （例如展开二级菜单）。
  final VoidCallback? onTap;

  const AnimatedMenuEntry({
    this.value,
    required this.child,
    this.height = 40,
    this.onTap,
  }) : isDivider = false;

  const AnimatedMenuEntry.divider()
    : value = null,
      child = const SizedBox.shrink(),
      isDivider = true,
      height = 9,
      onTap = null;

  bool get enabled => value != null || onTap != null;
}

class _AnimatedMenuRoute<T> extends PopupRoute<T> {
  _AnimatedMenuRoute({
    required this.position,
    required this.screenSize,
    required this.items,
    required this.constraints,
    this.width,
    required this.capturedThemes,
    required this.barrierLabel,
    required this.reduceMotion,
  });

  final Offset position;
  final Size screenSize;
  final List<AnimatedMenuEntry<T>> items;
  final BoxConstraints constraints;

  /// 固定宽度（null = 按内容自适应，见 [showAnimatedMenu]）。
  final double? width;
  final CapturedThemes capturedThemes;
  final bool reduceMotion;

  bool get _animationsDisabled {
    final routeContext = navigator?.context;
    return routeContext == null
        ? reduceMotion
        : MediaQuery.disableAnimationsOf(routeContext) ||
              GlassAccessibilityData.of(routeContext).reduceMotion;
  }

  bool _settleScheduled = false;

  @override
  final String barrierLabel;

  /// 缓动曲线缓存。
  ///
  /// buildTransitions 在过渡期间每帧都会跑：每帧新建 CurvedAnimation 会让它
  /// 向 animation 注册的监听一路累积（自己从不注销），一次开/关就残留几十个
  /// 孤儿监听。这里建一次、复用到 route 销毁。
  CurvedAnimation? _fade;
  CurvedAnimation? _scale;

  @override
  void dispose() {
    _fade?.dispose();
    _scale?.dispose();
    super.dispose();
  }

  @override
  Duration get transitionDuration =>
      _animationsDisabled ? Duration.zero : const Duration(milliseconds: 200);

  @override
  Duration get reverseTransitionDuration =>
      _animationsDisabled ? Duration.zero : const Duration(milliseconds: 140);

  @override
  bool get barrierDismissible => true;

  @override
  Color? get barrierColor => null;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final menu = _AnimatedMenuBody<T>(
      items: items,
      constraints: constraints,
      width: width,
      onSelected: (v) => Navigator.of(context).pop(v),
    );
    final media = MediaQuery.of(context);
    final avoidInsets = EdgeInsets.fromLTRB(
      math.max(media.padding.left, media.viewInsets.left),
      math.max(media.padding.top, media.viewInsets.top),
      math.max(media.padding.right, media.viewInsets.right),
      math.max(media.padding.bottom, media.viewInsets.bottom),
    );
    return CustomSingleChildLayout(
      delegate: _MenuLayoutDelegate(
        position: position,
        screenSize: screenSize,
        avoidInsets: avoidInsets,
      ),
      child: capturedThemes.wrap(
        Semantics(
          scopesRoute: true,
          explicitChildNodes: true,
          child: FocusScope(
            child: FocusTraversalGroup(
              policy: WidgetOrderTraversalPolicy(),
              child: Shortcuts(
                shortcuts: const <ShortcutActivator, Intent>{
                  SingleActivator(LogicalKeyboardKey.arrowDown):
                      NextFocusIntent(),
                  SingleActivator(LogicalKeyboardKey.arrowUp):
                      PreviousFocusIntent(),
                  SingleActivator(LogicalKeyboardKey.escape): DismissIntent(),
                },
                child: Actions(
                  actions: <Type, Action<Intent>>{
                    DismissIntent: CallbackAction<DismissIntent>(
                      onInvoke: (_) {
                        Navigator.of(context).maybePop();
                        return null;
                      },
                    ),
                  },
                  child: menu,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context) ||
        GlassAccessibilityData.of(context).reduceMotion) {
      if (controller?.isAnimating == true && !_settleScheduled) {
        _settleScheduled = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _settleScheduled = false;
          final current = controller;
          if (navigator != null && current != null && current.isAnimating) {
            current.value = current.status == AnimationStatus.reverse ? 0 : 1;
          }
        });
      }
      return child;
    }
    final curved = _fade ??= CurvedAnimation(
      parent: animation,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
    // 锚点：菜单从靠近点击处的那个角「长出来」，比整体居中缩放更自然。
    final alignX = position.dx > screenSize.width / 2 ? 1.0 : -1.0;
    final alignY = position.dy > screenSize.height / 2 ? 1.0 : -1.0;
    // 用户要求：下拉菜单要「缩放展开」而不是老式瞬时弹出。
    // 0.96 → 0.86 让缩放可感知，easeOutBack 带一点过冲，与 OptionMenuBar /
    // ScaleMenuButton 的浮层动画保持同一语言（同一时长、同一曲线、同一锚点规则）。
    // reverseCurve 必须给：收起时若沿用 easeOutBack，头几帧 scale 会先涨到
    // ~1.006 再缩，肉眼能看到「先弹一下再收」。
    final scale = _scale ??= CurvedAnimation(
      parent: animation,
      curve: Curves.easeOutBack,
      reverseCurve: Curves.easeInCubic,
    );
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.86, end: 1.0).animate(scale),
        alignment: Alignment(alignX, alignY),
        child: child,
      ),
    );
  }
}

/// 菜单定位：优先在点击点右下展开，空间不足时翻转到左/上，并留 8px 边距。
class _MenuLayoutDelegate extends SingleChildLayoutDelegate {
  _MenuLayoutDelegate({
    required this.position,
    required this.screenSize,
    required this.avoidInsets,
  });

  final Offset position;
  final Size screenSize;
  final EdgeInsets avoidInsets;

  static const double _margin = 8;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints.loose(
      Size(
        math.max(
          0,
          constraints.maxWidth - avoidInsets.horizontal - _margin * 2,
        ),
        math.max(0, constraints.maxHeight - avoidInsets.vertical - _margin * 2),
      ),
    );
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final left = avoidInsets.left + _margin;
    final top = avoidInsets.top + _margin;
    final right = math.max(
      left,
      size.width - avoidInsets.right - _margin - childSize.width,
    );
    final bottom = math.max(
      top,
      size.height - avoidInsets.bottom - _margin - childSize.height,
    );
    var x = position.dx;
    var y = position.dy;
    if (x > right) x -= childSize.width;
    if (y > bottom) y -= childSize.height;
    return Offset(x.clamp(left, right), y.clamp(top, bottom));
  }

  @override
  bool shouldRelayout(_MenuLayoutDelegate old) =>
      old.position != position ||
      old.screenSize != screenSize ||
      old.avoidInsets != avoidInsets;
}

class _AnimatedMenuBody<T> extends StatelessWidget {
  const _AnimatedMenuBody({
    required this.items,
    required this.constraints,
    required this.onSelected,
    this.width,
  });

  final List<AnimatedMenuEntry<T>> items;
  final BoxConstraints constraints;
  final ValueChanged<T?> onSelected;

  /// 固定宽度（null = 走 IntrinsicWidth 按内容自适应）。
  final double? width;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final popupTheme = Theme.of(context).popupMenuTheme;
    // 圆角直接取主题 popupMenuTheme（现为 14），与 OptionMenuBar / AppDropdown
    // 的浮层保持一致；主题未配置时回退到同一数值。
    final themeShape = popupTheme.shape;
    var radius = BorderRadius.circular(14);
    if (themeShape is RoundedRectangleBorder &&
        themeShape.borderRadius is BorderRadius) {
      radius = themeShape.borderRadius as BorderRadius;
    }
    // 条目列表先单独构造：下面按 width 决定是否再套一层 IntrinsicWidth。
    final focusEntry = items.where((entry) => entry.enabled).firstOrNull;
    final list = SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final item in items)
            if (item.isDivider)
              Divider(
                height: item.height,
                thickness: 1,
                color: scheme.outlineVariant.withAlpha(90),
              )
            else
              _MenuRow<T>(
                item: item,
                onSelected: onSelected,
                autofocus: identical(item, focusEntry),
              ),
        ],
      ),
    );
    // 给定宽度时直接用它：省掉 IntrinsicWidth 对整个条目列表的固有尺寸遍历。
    final body = width != null
        ? SizedBox(width: width, child: list)
        : IntrinsicWidth(stepWidth: 1, child: list);
    // 右键 / 更多菜单与下拉浮层共用同一套材质（设置 → 下拉菜单外观）：
    // 选「液态 / 毛玻璃」时为着色玻璃菜单，「主题 / 灰色」仍是实色。
    // 仅移动端：桌面端右键菜单保持原来的主题实色面板。
    final appearance =
        !isMobilePlatform ||
            MediaQuery.highContrastOf(context) ||
            GlassAccessibilityData.of(context).reduceTransparency
        ? 'theme'
        : context.select<AppState?, String>(
            (s) => s?.config.dropdownAppearance ?? 'theme',
          );
    if (!isMobilePlatform || appearance == 'theme') {
      // 主题档 / 桌面端保持旧外观（主题 popupMenuTheme 的颜色与阴影）。
      return ConstrainedBox(
        constraints: constraints,
        child: Material(
          color: (popupTheme.color ?? scheme.surface).withAlpha(255),
          elevation: popupTheme.elevation ?? 8,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: body,
        ),
      );
    }
    final tuning = glassTuningOf(context);
    final gpu = gpuGlassEnabledOf(context);
    final routeAnimation = ModalRoute.of(context)?.animation;
    Widget panelFor(bool live) => optionMenuPanel(
      context: context,
      scheme: scheme,
      appearance: appearance,
      tuning: tuning,
      radius: radius.topLeft.x,
      gpuGlass: gpu,
      liveGlass: live,
      child: body,
    );
    return ConstrainedBox(
      constraints: constraints,
      // 缩放 / 淡入动画期间不跑实时背景模糊（淡入的 BackdropFilter 既掉帧又会闪黑），
      // 动画落定后再开启。
      child: routeAnimation == null
          ? panelFor(true)
          : _SettledGlass(animation: routeAnimation, builder: panelFor),
    );
  }
}

/// 路由动画完全展开（completed）时才返回 live = true。
class _SettledGlass extends StatefulWidget {
  const _SettledGlass({required this.animation, required this.builder});

  final Animation<double> animation;
  final Widget Function(bool live) builder;

  @override
  State<_SettledGlass> createState() => _SettledGlassState();
}

class _SettledGlassState extends State<_SettledGlass> {
  late bool _live;

  @override
  void initState() {
    super.initState();
    _live = widget.animation.status == AnimationStatus.completed;
    widget.animation.addStatusListener(_onStatus);
  }

  @override
  void didUpdateWidget(covariant _SettledGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeStatusListener(_onStatus);
      widget.animation.addStatusListener(_onStatus);
      _live = widget.animation.status == AnimationStatus.completed;
    }
  }

  void _onStatus(AnimationStatus status) {
    final live = status == AnimationStatus.completed;
    if (live != _live && mounted) setState(() => _live = live);
  }

  @override
  void dispose() {
    widget.animation.removeStatusListener(_onStatus);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(_live);
}

class _MenuRow<T> extends StatelessWidget {
  const _MenuRow({
    required this.item,
    required this.onSelected,
    required this.autofocus,
  });

  final AnimatedMenuEntry<T> item;
  final ValueChanged<T?> onSelected;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final row = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: math.max(item.height, isMobilePlatform ? 44 : 28),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Align(
          alignment: AlignmentDirectional.centerStart,
          child: item.child,
        ),
      ),
    );
    if (!item.enabled) return row;
    return AppControl(
      autofocus: autofocus,
      borderRadius: BorderRadius.circular(8),
      onTap: () {
        if (item.onTap != null) {
          item.onTap!();
        } else {
          onSelected(item.value);
        }
      },
      child: row,
    );
  }
}
