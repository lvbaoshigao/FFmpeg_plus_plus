import 'dart:math' as math;

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';

import '../platform/app_platform.dart';
import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_surface_style.dart';
import 'app_menu_transition.dart';
import 'liquid_glass_fallback.dart';
import 'option_menu_bar.dart' show optionMenuPanel;

/// 弹出菜单的统一宽度约束。
///
/// 为什么需要：`showMenu` / `PopupMenuButton` 默认按「最长条目内容」撑开宽度。
/// 节点类型菜单的条目是「色块图标 + 中英标签 + 媒体标签」，在桌面端会把菜单
/// 拉到数百像素宽（用户反馈「PC 端菜单选项宽度极大」）。这里给出与主题
/// popupMenuTheme 一致的显式约束，供各调用点直接复用。
const BoxConstraints kPopupMenuConstraints = BoxConstraints(
  minWidth: 44,
  maxWidth: 280,
);

/// 移动端菜单更窄（屏幕宽度有限，过宽会遮住画布）。
const BoxConstraints kPopupMenuConstraintsMobile = BoxConstraints(
  minWidth: 44,
  maxWidth: 200,
);

/// 按平台选择菜单宽度约束。
BoxConstraints popupConstraints() =>
    isMobilePlatform ? kPopupMenuConstraintsMobile : kPopupMenuConstraints;

/// An anchored action menu sharing popup selection geometry and spring motion.
/// The glass backdrop stays live while the menu reveals or reverses.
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

  /// Actual trigger/icon bounds in global coordinates. When omitted, a compact
  /// trigger context is measured, or the pointer position supplies a 24px seed.
  Rect? sourceRect,
  BuildContext? sourceContext,
}) {
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  final screen = overlay?.size ?? MediaQuery.sizeOf(context);
  final measured = appMenuGlobalRectOf(sourceContext ?? context);
  final source =
      sourceRect ??
      (sourceContext != null ||
              (measured != null &&
                  measured.width <= 144 &&
                  measured.height <= 88)
          ? measured
          : null) ??
      Rect.fromCenter(center: position, width: 24, height: 24);
  return Navigator.of(context).push(
    _AnimatedMenuRoute<T>(
      position: position,
      sourceRect: source,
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
    required this.sourceRect,
    required this.screenSize,
    required this.items,
    required this.constraints,
    this.width,
    required this.capturedThemes,
    required this.barrierLabel,
    required this.reduceMotion,
  });

  final Offset position;
  final Rect sourceRect;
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

  @override
  Duration get transitionDuration =>
      _animationsDisabled ? Duration.zero : AppMenuMotion.openDuration;

  @override
  Duration get reverseTransitionDuration =>
      _animationsDisabled ? Duration.zero : AppMenuMotion.closeDuration;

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
    final layout = _MenuLayoutDelegate(
      position: position,
      screenSize: screenSize,
      avoidInsets: avoidInsets,
    );
    return CustomSingleChildLayout(
      delegate: layout,
      child: AppMenuTransition(
        animation: animation,
        reduceMotion: _animationsDisabled,
        alignment: Alignment.topLeft,
        alignmentForSize: layout.anchorAlignment,
        sourceRectForSize: (size) =>
            sourceRect.shift(-layout.getPositionForChild(screenSize, size)),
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
    return child;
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

  Alignment anchorAlignment(Size childSize) {
    if (childSize.isEmpty) return Alignment.topLeft;
    final origin = getPositionForChild(screenSize, childSize);
    return Alignment(
      (2 * (position.dx - origin.dx) / childSize.width - 1).clamp(-1.0, 1.0),
      (2 * (position.dy - origin.dy) / childSize.height - 1).clamp(-1.0, 1.0),
    );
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
    // Context and action menus follow the active navigation preset, sharing
    // dropdown materials and the same opaque accessibility fallback.
    final configuredAppearance = AppSurfaceTheme.of(context).menuAppearance;
    final appearance =
        MediaQuery.highContrastOf(context) ||
            GlassAccessibilityData.of(context).reduceTransparency
        ? 'theme'
        : configuredAppearance;
    final tuning = glassTuningOf(context);
    final gpu = gpuGlassEnabledOf(context);
    return ConstrainedBox(
      constraints: constraints,
      child: optionMenuPanel(
        context: context,
        scheme: scheme,
        appearance: appearance,
        tuning: tuning,
        radius: radius.topLeft.x,
        gpuGlass: gpu,
        child: body,
      ),
    );
  }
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
    final scheme = Theme.of(context).colorScheme;
    final row = ConstrainedBox(
      constraints: BoxConstraints(minHeight: math.max(item.height, 44)),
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
      key: ValueKey('app-menu-action-${item.value}'),
      autofocus: autofocus,
      appearance: AppControlAppearance.flat,
      overlay: true,
      borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed) ||
            states.contains(WidgetState.hovered) ||
            states.contains(WidgetState.focused)) {
          return Colors.white.withValues(
            alpha: scheme.brightness == Brightness.dark ? 0.12 : 0.22,
          );
        }
        return Colors.transparent;
      }),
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
