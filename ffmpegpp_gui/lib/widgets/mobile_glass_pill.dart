import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_control_style.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_interaction_motion.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/app_press_feedback.dart';
import '../theme/app_surface_style.dart' show CardMaterialSurface;
import '../theme/mobile_ui.dart';
import 'app_card.dart' show MobileSmokeGlassSurface, SurfaceStyle;
import 'app_icon.dart';
import 'liquid_glass_fallback.dart';
import 'mobile_bottom_nav.dart' show appNavigationGlassSettingsOf;
import 'reading_glass_surface.dart';

/// 移动端「药丸」容器 —— 顶部菜单栏样式（AppConfig.pillStyle）由它接管。
///
/// 四种样式：
/// - liquid：liquid_glass_widgets 中性 regular 导航玻璃（自动跨平台回退）
/// - blur：扁平高斯模糊（BackdropFilter）
/// - theme：跟随主题色（纯色药丸）
/// - gray：灰色（纯色药丸）
///
/// 供顶栏标题药丸、顶栏操作长药丸、搜索框药丸等复用。
///
/// [pressable] 为 true 时（用于「内部无可点击元素」的药丸，如左上角标题药丸），
/// 按下短促收缩并显示轮廓内高光，松手弹簧释放；内部 action 独立反馈。
class MobileGlassPill extends StatefulWidget {
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? margin;
  final bool pressable;
  final VoidCallback? onTap;

  /// Minimum pill height. Content may grow with the system text size.
  final double? height;

  /// Optional surface override for panels that reuse this renderer.
  final String? style;

  /// Use solid for pills embedded in scrolling content; glass is navigation only.
  final glass.GlassSurfaceStyle surfaceStyle;

  const MobileGlassPill({
    super.key,
    required this.child,
    this.radius = 18,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
    this.margin,
    this.pressable = false,
    this.onTap,
    this.height,
    this.style,
    this.surfaceStyle = glass.GlassSurfaceStyle.glass,
  });

  @override
  State<MobileGlassPill> createState() => _MobileGlassPillState();
}

/// 药丸内紧凑圆形图标按钮 —— **全应用移动端顶栏动作按钮的唯一实现**。
/// 与主界面（项目页）"搜索/导入/容器/+"按钮逐像素一致。
///
/// [size] controls the visible disk. The action target is at least 44 logical
/// pixels where constraints allow and includes the padding.
class MobileGlassPillAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color? color;
  final Color? bg;
  final VoidCallback? onTap;

  /// 按钮直径（默认 [MobileUi.actionButtonSize]）
  final double size;

  /// 图标尺寸（默认 [MobileUi.actionIconSize]）
  final double iconSize;

  /// 覆盖默认内边距（默认移动端 h1/v2，桌面端 h2/v2）
  final EdgeInsetsGeometry? padding;

  /// 移动端最小可点尺寸（默认 [MobileUi.pillHeight] = 44）。
  /// 紧凑工具栏可缩小视觉表面，实际交互命中区仍应至少保持 44。
  final double minTarget;

  /// 是否在图标下绘制 [bg] 指定的圆形底盘（默认 true，桌面端生效）。
  ///
  /// 移动端本来就**不画**圆盘（见下方 build 里的说明）。桌面端顶栏如果也把
  /// [bg] 画成一圈实色圆，会出现两个问题：圆盘直径（size + 内边距）比药丸内
  /// 边距更宽，视觉上顶到玻璃边缘；动态主题色也会混进中性玻璃面。
  /// 需要「只有图标、没有彩色圆圈」的调用点传 false，此时图标前景色完全由
  /// [color] 决定（调用方自己保证在玻璃面上可读）。
  final bool showDisk;

  const MobileGlassPillAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.color,
    required this.onTap,
    this.bg,
    this.size = MobileUi.actionButtonSize,
    this.iconSize = MobileUi.actionIconSize,
    this.padding,
    this.minTarget = MobileUi.pillHeight,
    this.showDisk = true,
  });

  @override
  Widget build(BuildContext context) {
    final mobile = isMobilePlatform;
    final pad =
        padding ??
        EdgeInsets.symmetric(horizontal: mobile ? 1 : 2, vertical: 2);
    // 移动端玻璃药丸里不再画主题色（莫奈）实心圆：圆盘既会溢出药丸内边距，
    // 又让动态色混进中性玻璃。图标统一用中性前景色，层级靠分组表达。
    // 桌面端默认仍保留调用方要求的圆盘，但可以由 [showDisk] 显式关掉。
    final Color? disk = (mobile || !showDisk) ? null : bg;
    final Color? glyphColor = mobile && bg != null
        ? Theme.of(context).colorScheme.onSurface
        : color;
    final decoration = BoxDecoration(color: disk, shape: BoxShape.circle);
    final glyph = SizedBox.square(
      dimension: size,
      child: AppIcon(icon, size: iconSize, color: glyphColor),
    );
    Widget face = Padding(
      padding: pad,
      child: DecoratedBox(decoration: decoration, child: glyph),
    );
    final target = minTarget.clamp(
      AppDesignTokens.minimumTouchTarget,
      double.infinity,
    );
    face = ConstrainedBox(
      constraints: BoxConstraints(minWidth: target, minHeight: target),
      child: Align(widthFactor: 1, heightFactor: 1, child: face),
    );
    final action = AppControl(
      onTap: onTap,
      pressMotion: true,
      pressedScale: 0.94,
      borderRadius: BorderRadius.circular(mobile ? 22 : size / 2),
      child: face,
    );
    return Tooltip(
      message: tooltip,
      excludeFromSemantics: true,
      child: Semantics(
        label: tooltip,
        button: true,
        enabled: onTap != null,
        child: action,
      ),
    );
  }
}

/// Paints feedback above the stable glass without creating an opacity layer.
class _PillPressPainter extends CustomPainter {
  const _PillPressPainter({
    required this.amount,
    required this.radius,
    required this.color,
  });

  final double amount;
  final double radius;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (amount <= 0 || size.isEmpty) return;
    final shape = RRect.fromRectAndRadius(
      (Offset.zero & size).deflate(0.5),
      Radius.circular(radius),
    );
    canvas.drawRRect(
      shape,
      Paint()..color = color.withValues(alpha: color.a * amount),
    );
    canvas.drawRRect(
      shape,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = color.withValues(alpha: color.a * amount * 0.8),
    );
  }

  @override
  bool shouldRepaint(_PillPressPainter oldDelegate) =>
      oldDelegate.amount != amount ||
      oldDelegate.color != color ||
      oldDelegate.radius != radius;
}

/// 药丸样式渲染相关的配置指纹，只有它变化时玻璃节点才重建。
@immutable
class _PillGlassKey {
  /// 顶部药丸样式（pillStyle 四值：theme/liquid/blur/gray）
  final String style;
  final bool clear;
  final double op;
  final int primary;
  final bool useThemeColor;
  final int second;

  /// 「设置 → 样式 → 玻璃底色遵循主题色」：玻璃 tint 用主题色而非 surface 灰
  /// （此前只有桌面端 GlassPanel 读它，移动端药丸不读 → 开关表现为「无效」）。
  final bool follow;

  /// 玻璃细节（模糊度 / 通透度 / 高光强度与位置 / 边缘光）
  final GlassTuning tuning;

  /// 主题色协调度（避免直接铺 scheme.primary 过亮）
  final double tone;
  const _PillGlassKey({
    required this.style,
    required this.clear,
    required this.op,
    required this.primary,
    required this.useThemeColor,
    required this.second,
    required this.follow,
    required this.tuning,
    required this.tone,
  });

  @override
  bool operator ==(Object other) =>
      other is _PillGlassKey &&
      other.style == style &&
      other.clear == clear &&
      other.op == op &&
      other.primary == primary &&
      other.useThemeColor == useThemeColor &&
      other.second == second &&
      other.follow == follow &&
      other.tuning == tuning &&
      other.tone == tone;

  @override
  int get hashCode => Object.hash(
    style,
    clear,
    op,
    primary,
    useThemeColor,
    second,
    follow,
    tuning,
    tone,
  );
}

class _MobileGlassPillState extends State<MobileGlassPill> {
  int? _pointer;
  Offset? _origin;
  final _pressed = ValueNotifier(false);
  bool _showFocus = false;
  final GlobalKey _contentKey = GlobalKey(
    debugLabel: 'navigation-pill-content',
  );

  void _setPressed(bool value) => _pressed.value = value;

  @override
  void dispose() {
    _pressed.dispose();
    super.dispose();
  }

  void _pointerDown(PointerDownEvent event) {
    if (_pointer != null || event.buttons != 1) return;
    _pointer = event.pointer;
    _origin = event.position;
    _setPressed(true);
  }

  void _pointerMove(PointerMoveEvent event) {
    if (event.pointer != _pointer) return;
    if (_origin != null && (event.position - _origin!).distance > 12) {
      // A scroll/drag keeps its original gesture arena; only release the light.
      _setPressed(false);
    }
  }

  void _pointerEnd(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _origin = null;
    _setPressed(false);
  }

  Widget _pressSurface(Widget child) {
    final reduced =
        AppInteractionMotion.reduceMotionOf(context) ||
        glass.GlassAccessibilityData.of(context).reduceMotion;
    final scheme = Theme.of(context).colorScheme;
    final color = MediaQuery.highContrastOf(context)
        ? scheme.onSurface.withValues(alpha: 0.16)
        : AppPressFeedback.softOverlay(scheme, true);
    return ValueListenableBuilder<bool>(
      valueListenable: _pressed,
      child: child,
      builder: (context, pressed, child) => AppPressMotion(
        key: const ValueKey('pill_press_feedback'),
        pressed: pressed,
        reduceMotion: reduced,
        pressedScale: isMobilePlatform ? 0.96 : 0.985,
        surfaceBuilder: (context, amount, child) => CustomPaint(
          foregroundPainter: _PillPressPainter(
            amount: amount,
            radius: widget.radius,
            color: color.withValues(
              alpha: color.a * MobileGlassFade.opacityOf(context),
            ),
          ),
          child: child,
        ),
        child: child!,
      ),
    );
  }

  _PillGlassKey _keyOf(AppState s) {
    final cfg = s.config;
    final material = cfg.cardMaterial;
    final useCardMaterial = widget.style == null;
    final followsTheme = useCardMaterial
        ? material.followsTheme
        : cfg.glassFollowTheme;
    return _PillGlassKey(
      style: cfg.cardMaterial.surfaceStyle,
      clear: cfg.cardMaterial.isClear,
      op: cfg.cardOpacity,
      primary: cfg.themeColor,
      useThemeColor: cfg.useThemeColor,
      second: cfg.themeColor2,
      follow: followsTheme,
      // Floating card actions share the card material, not the navigation
      // preset's legacy tuning. Explicit style overrides keep their own tuning.
      tuning: useCardMaterial
          ? GlassTuning(
              blur: material.blurSigma,
              clarity: material.isClear ? 0.9 : 0.45,
              highlight: material.isLiquid ? 1 : 0,
              edge: material.isLiquid ? 1 : 0.5,
            )
          : GlassTuning(
              blur: cfg.glassBlur,
              clarity: cfg.glassClarity,
              highlight: cfg.glassHighlight,
              lightPos: cfg.glassLightPos,
              edge: cfg.glassEdge,
            ),
      tone: cfg.themeTone,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final key = context.select<AppState, _PillGlassKey>(_keyOf);
    final style = SurfaceStyle.normalize(widget.style ?? key.style);
    final corners = BorderRadius.circular(widget.radius);
    final padding = widget.padding.resolve(Directionality.of(context));
    final height = widget.height;
    final fade = MobileGlassFade.opacityOf(context);
    Widget finishSurface(Widget surface) => _finish(surface);
    // Fade only foreground content through Opacity. A backdrop/glass layer must
    // remain in the parent scene, outside any fractional-opacity saveLayer.
    final persistentContent = Opacity(
      opacity: fade,
      child: KeyedSubtree(key: _contentKey, child: widget.child),
    );
    Widget content = Padding(
      padding: padding,
      child: height == null
          ? persistentContent
          : ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: (height - padding.vertical).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
              child: Center(widthFactor: 1, child: persistentContent),
            ),
    );
    // At zero visibility remove all sampling surfaces, not just their paint.
    // The persistent content key keeps text drafts and focus alive while the
    // material switches between normal, accessibility, inherited-solid and fade.
    if (fade <= 0) return finishSurface(content);
    final inheritedSolid =
        glass.InheritedGlassSurfaceStyle.maybeOf(context) ==
        glass.GlassSurfaceStyle.solid;
    final contentSolid =
        inheritedSolid || widget.surfaceStyle == glass.GlassSurfaceStyle.solid;
    // A pill placed inside an existing glass panel is just a layout group.
    // Creating another backdrop here would both degrade refraction and multiply
    // captures for every action in that panel (README: no glass-on-glass).
    final insideGlass =
        context
            .dependOnInheritedWidgetOfExactType<glass.InheritedLiquidGlass>()
            ?.avoidsRefraction ??
        false;
    if (insideGlass && !contentSolid) {
      return finishSurface(content);
    }
    // Transparent cards and floating bubbles share the same clear reading lens.
    // Render it in place so the fixed 44px action hit area is not inset by a
    // second card wrapper; clear material remains visually distinct from liquid.
    if (widget.style == null && key.clear && !contentSolid) {
      final preset = scheme.brightness == Brightness.dark
          ? glass.LiquidGlassSettings.ios27Dark
          : glass.LiquidGlassSettings.ios27Light;
      final inherited = glass.GlassThemeData.of(context).settingsFor(context);
      final base = inherited?.applyTo(preset) ?? preset;
      final clearSurface = ReadingGlassSurface(
        radius: widget.radius,
        padding: EdgeInsets.zero,
        settings: base.copyWith(
          blur: effectiveGlassSigma(key.tuning.blur),
          glassColor: AppDesignTokens.content(scheme.brightness).withAlpha(
            (base.glassColor.a * 255 * key.op * key.tuning.tintScale)
                .round()
                .clamp(0, 255),
          ),
          lightIntensity: base.lightIntensity * key.tuning.highlight,
          rimLight: base.rimLight * key.tuning.edge,
        ),
        highlight: key.tuning.highlight,
        child: content,
      );
      return finishSurface(
        withConfigurableBorder(context, clearSurface, radius: corners),
      );
    }
    final solid =
        contentSolid ||
        style == SurfaceStyle.theme ||
        style == SurfaceStyle.gray;
    final accessibility = glass.GlassAccessibilityData.of(context);
    final highContrast = MediaQuery.highContrastOf(context);
    // Reduced motion stops tactile movement without replacing the material.
    if (solid || accessibility.reduceTransparency || highContrast) {
      final neutral = contentSolid
          ? AppDesignTokens.content(scheme.brightness)
          : AppNeutralSurface.card(scheme.brightness);
      final tint =
          !contentSolid &&
              style == SurfaceStyle.theme &&
              key.useThemeColor &&
              !accessibility.reduceTransparency &&
              !highContrast
          ? Color.lerp(neutral, harmonizedAccent(scheme, key.tone), 0.16)!
          : neutral;
      content = glass.GlassContainer.card(
        surfaceStyle: glass.GlassSurfaceStyle.solid,
        color: tint.withValues(alpha: tint.a * fade),
        shape: glass.LiquidRoundedRectangle(borderRadius: widget.radius),
        padding: EdgeInsets.zero,
        child: content,
      );
      if (accessibility.reduceTransparency || highContrast) {
        content = DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: corners,
            border: Border.all(
              color: scheme.onSurface.withValues(alpha: 0.4 * fade),
            ),
          ),
          child: content,
        );
      }
    } else if (style == SurfaceStyle.blur) {
      // Keep floating pills on the same matte renderer as frosted cards and
      // panels. This preserves the shared tint, contrast, rim, and blur rules
      // instead of maintaining a second raw BackdropFilter implementation.
      content = MobileSmokeGlassSurface(
        borderRadius: corners,
        padding: EdgeInsets.zero,
        sigma: key.tuning.blur,
        opacity: key.op,
        tintScale: key.tuning.tintScale,
        edge: key.tuning.edge,
        themeAccent: key.follow && key.useThemeColor
            ? themedGlassBase(scheme, key.tone, true, second: key.second)
            : null,
        child: content,
      );
    } else {
      final navigationSettings = appNavigationGlassSettingsOf(
        context,
        tuning: key.tuning,
        opacity: key.op,
        accent: key.follow && key.useThemeColor
            ? themedGlassBase(scheme, key.tone, true, second: key.second)
            : null,
      );
      final settings = widget.style != null
          ? navigationSettings
          : navigationSettings.copyWith(
              // The card material owns blur and density. Native preset frost
              // would otherwise add another film and override low blur values.
              blur: effectiveGlassSigma(key.tuning.blur),
              glassColor: AppDesignTokens.content(scheme.brightness).withAlpha(
                ((scheme.brightness == Brightness.dark ? 54 : 72) *
                        key.op *
                        key.tuning.tintScale)
                    .round()
                    .clamp(0, 255),
              ),
              bodyMode: glass.GlassBodyMode.clear,
              frost: 0,
              frostOpacity: 0,
              thickness: 10,
              edgeAbsorption: 0,
              bodyShade: 0,
              rimShade: 0,
              rimShadeEnds: 0,
              lightIntensity: 0.1 * key.tuning.highlight,
              rimLight: 0.65 * key.tuning.edge,
            );
      content = glass.GlassContainer(
        key: const ValueKey('navigation-pill-glass'),
        useOwnLayer: true,
        // Static toolbar platters stay inexpensive; lifted tab lenses retain
        // premium optics in GlassTabBar itself.
        quality: glass.GlassQuality.standard,
        shape: glass.LiquidRoundedRectangle(borderRadius: widget.radius),
        settings: settings.copyWith(visibility: fade),
        child: content,
      );
    }
    return finishSurface(
      withConfigurableBorder(context, content, radius: corners),
    );
  }

  // A glass action's existing surface owns its tactile response. Do not add
  // another gesture/semantic button, or shrink only the glyph inside its shell.
  bool _containsOnlyActions(Widget child) {
    if (child is MobileGlassPillAction) return child.onTap != null;
    if (child is! Row || child.children.isEmpty) return false;
    return child.children.any(
          (child) => child is MobileGlassPillAction && child.onTap != null,
        ) &&
        child.children.every(
          (child) => child is MobileGlassPillAction || child is SizedBox,
        );
  }

  Widget _finish(Widget result) {
    final activate = widget.onTap;
    final actionSurface = _containsOnlyActions(widget.child);
    if (widget.pressable || activate != null || actionSurface) {
      if (_showFocus && activate != null) {
        result = DecoratedBox(
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            border: Border.all(
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: MobileGlassFade.opacityOf(context)),
              width: 2,
            ),
          ),
          child: result,
        );
      }
      result = _pressSurface(result);
      if (activate != null) {
        result = ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: MobileUi.pillHeight,
            minHeight: MobileUi.pillHeight,
          ),
          child: Align(widthFactor: 1, heightFactor: 1, child: result),
        );
      }
      // Pointer feedback preserves child gestures and cancels on scroll.
      result = Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerEnd,
        onPointerCancel: _pointerEnd,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: activate,
          child: result,
        ),
      );
      if (activate != null) {
        Object? invoke(Intent _) {
          activate();
          return null;
        }

        result = Semantics(
          button: true,
          child: FocusableActionDetector(
            onShowFocusHighlight: (show) {
              if (_showFocus != show) setState(() => _showFocus = show);
            },
            actions: {
              ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: invoke),
              ButtonActivateIntent: CallbackAction<ButtonActivateIntent>(
                onInvoke: invoke,
              ),
            },
            child: result,
          ),
        );
      }
    }
    final margin = widget.margin;
    return margin == null ? result : Padding(padding: margin, child: result);
  }
}
