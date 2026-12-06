import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/mobile_visual_theme.dart';
import 'app_card.dart' show MobileSmokeGlassSurface, SurfaceStyle;
import 'desktop_resize_scope.dart';
import 'liquid_glass_fallback.dart';

export 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassSurfaceStyle;

/// Shared content panel. Content is explicitly opaque by default.
///
/// Use [GlassPanel.floating] only for navigation, tools or overlays. The floating
/// constructor retains the configured liquid / blur / theme / gray choices,
/// without allowing content-card preferences to disable navigation glass.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final int? tintAlpha;
  final String? style;
  final glass.GlassSurfaceStyle surfaceStyle;

  const GlassPanel({
    super.key,
    required this.child,
    this.radius = AppDesignTokens.cardRadius,
    this.blur = 12,
    this.padding,
    this.tintAlpha,
    this.style,
    this.surfaceStyle = glass.GlassSurfaceStyle.solid,
  });

  const GlassPanel.floating({
    super.key,
    required this.child,
    this.radius = 18,
    this.blur = 12,
    this.padding,
    this.tintAlpha,
    this.style,
  }) : surfaceStyle = glass.GlassSurfaceStyle.glass;

  @override
  Widget build(BuildContext context) => withConfigurableBorder(
    context,
    _buildPanel(context),
    radius: BorderRadius.circular(radius),
  );

  Widget _buildPanel(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final highContrast = MediaQuery.highContrastOf(context);
    final accessibility = glass.GlassAccessibilityData.of(context);
    final globalEffect = context.select<AppState, String>(
      (state) => state.config.glassEffect,
    );
    final opacity = context
        .select<AppState, double>((state) => state.config.cardOpacity)
        .clamp(0.0, 1.0);
    final useThemeColor = context.select<AppState, bool>(
      (state) => state.config.useThemeColor,
    );
    final follow = context.select<AppState, bool>(
      (state) => state.config.glassFollowTheme,
    );
    final themeColor = context.select<AppState, int>(
      (state) => state.config.themeColor,
    );
    final themeColor2 = context.select<AppState, int>(
      (state) => state.config.themeColor2,
    );
    final tone = context.select<AppState, double>(
      (state) => state.config.themeTone,
    );
    final effect = SurfaceStyle.normalize(style ?? globalEffect);
    final opaqueFallback = highContrast || accessibility.reduceTransparency;
    final floating = surfaceStyle == glass.GlassSurfaceStyle.glass;
    final glassEffect =
        effect == SurfaceStyle.liquid || effect == SurfaceStyle.blur;
    final neutral = MobileVisualTheme.of(context).enabled
        ? AppNeutralSurface.card(brightness)
        : AppDesignTokens.content(brightness);
    final accent = useThemeColor ? harmonizedAccent(scheme, tone) : neutral;
    final shape = glass.LiquidRoundedSuperellipse(borderRadius: radius);
    final br = BorderRadius.circular(radius);
    final content = Material(type: MaterialType.transparency, child: child);

    if (!floating || !glassEffect || opaqueFallback) {
      final themed = !opaqueFallback && effect == SurfaceStyle.theme;
      final base = themed
          ? accent
          : effect == SurfaceStyle.gray && !opaqueFallback
          ? AppNeutralSurface.card(brightness)
          : neutral;
      final colors = themed && useThemeColor && themeColor2 >= 0
          ? harmonizedAccentGradient(scheme, [
              Color(themeColor),
              Color(themeColor2),
            ], tone)
          : null;
      // Do not rely on the library's 1.x default: solid also propagates to
      // nested input wells, preventing an accidental second refractive layer.
      return glass.GlassContainer.card(
        surfaceStyle: glass.GlassSurfaceStyle.solid,
        shape: shape,
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        color: colors == null ? base.withAlpha(255) : Colors.transparent,
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: colors == null
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: colors
                        .map((color) => color.withAlpha(255))
                        .toList(),
                  ),
            border: highContrast
                ? Border.all(
                    color: AppDesignTokens.separator(
                      brightness,
                      highContrast: true,
                    ),
                  )
                : null,
          ),
          child: content,
        ),
      );
    }

    final tuning = glassTuningOf(context);
    final sigma = tunedGlassSigma(blur, tuning);
    if (effect == SurfaceStyle.blur) {
      return MobileSmokeGlassSurface(
        borderRadius: br,
        padding: padding,
        sigma: accessibility.reduceMotion ? 0 : sigma,
        blurEnabled: !DesktopResizeScope.isResizingOf(context),
        opacity: opacity,
        tintScale: tuning.tintScale,
        edge: tuning.edge,
        themeAccent: follow && useThemeColor ? accent : null,
        child: content,
      );
    }

    final preset = brightness == Brightness.dark
        ? glass.LiquidGlassSettings.ios27Dark
        : glass.LiquidGlassSettings.ios27Light;
    final inherited = glass.GlassThemeData.of(context).settingsFor(context);
    final base = inherited?.applyTo(preset) ?? preset;
    final tint = follow && useThemeColor
        ? themedGlassBase(scheme, tone, true, second: themeColor2)
        : base.glassColor;
    final alpha =
        ((tintAlpha ?? (base.glassColor.a * 255)) * opacity * tuning.tintScale)
            .round()
            .clamp(0, 255);
    final settings = base.copyWith(
      blur: sigma,
      glassColor: tint.withAlpha(alpha),
      lightIntensity: base.lightIntensity * tuning.highlight,
      lightAngle: base.lightAngle + tuning.lightPos * 3.141592653589793,
      rimLight: base.rimLight * tuning.edge,
      rimShade: base.rimShade * tuning.edge,
    );
    return glass.GlassContainer.card(
      surfaceStyle: glass.GlassSurfaceStyle.glass,
      shape: shape,
      padding: padding ?? EdgeInsets.zero,
      useOwnLayer: true,
      settings: settings,
      quality: accessibility.reduceMotion
          ? glass.GlassQuality.minimal
          : glass.GlassQuality.premium,
      clipBehavior: Clip.antiAlias,
      child: content,
    );
  }
}

/// 浮动液态玻璃顶栏（**仅桌面端**）—— 每个页面顶部的标题+操作按钮容器。
///
/// 移动端请用 mobile_ui.dart 的 `MobilePillTopBar`（主 Tab）或
/// mobile_top_bar.dart 的 `MobileSubPageTopBar`（二级页）：各调用点都已先按
/// `isMobilePlatform` 分流，因此本组件不再包含移动端分支（原分支依赖的
/// `MobileTopBar` 是不可达的死代码，已删除）。
class GlassTopBar extends StatelessWidget {
  static const double defaultHeight = 56;

  /// Standard bar height including the 12px top and 4px bottom margins.
  static const double defaultExtent = 12 + defaultHeight + 4;

  final Widget title;
  final List<Widget> actions;

  /// 绝对居中的内容（如设置页搜索框）
  final Widget? center;
  final double height;

  const GlassTopBar({
    super.key,
    required this.title,
    this.actions = const [],
    this.center,
    this.height = defaultHeight,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final menuStyle = context.select<AppState, String>(
      (s) => s.config.menuStyle,
    );
    final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final titleMinWidth = 88 * textScale.clamp(1.0, 1.5);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      // Keep the usual geometry, but let centered input grow with its text.
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: height),
        child: SizedBox(
          height: center == null ? height : null,
          child: GlassPanel.floating(
            radius: 18,
            style: menuStyle,
            child: Stack(
              children: [
                Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) => Row(
                      children: [
                        const SizedBox(width: 12),
                        Expanded(
                          child: DefaultTextStyle.merge(
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            child: title,
                          ),
                        ),
                        if (actions.isNotEmpty)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth:
                                  (constraints.maxWidth - 16 - titleMinWidth)
                                      .clamp(0.0, double.infinity),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: actions,
                              ),
                            ),
                          ),
                        const SizedBox(width: 4),
                      ],
                    ),
                  ),
                ),
                if (center != null)
                  Align(
                    alignment: Alignment.center,
                    heightFactor: 1,
                    child: center,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
