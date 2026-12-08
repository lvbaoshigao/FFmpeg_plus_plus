import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/mobile_visual_theme.dart';
import 'app_card.dart' show AppCard, MobileSmokeGlassSurface, SurfaceStyle;
import 'desktop_resize_scope.dart';
import 'liquid_glass_fallback.dart';
import 'reading_glass_surface.dart';

export 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassSurfaceStyle;

/// Follows the configured material unless a solid surface is explicitly needed.
/// The floating constructor follows navigation material independently of the
/// content-card glass preference. Both retain accessible opaque fallbacks.
class GlassPanel extends StatelessWidget {
  final Widget child;
  final double radius;
  final double blur;
  final EdgeInsetsGeometry? padding;
  final int? tintAlpha;
  final String? style;
  final glass.GlassSurfaceStyle surfaceStyle;
  final bool _floating;

  const GlassPanel({
    super.key,
    required this.child,
    this.radius = AppDesignTokens.cardRadius,
    this.blur = 12,
    this.padding,
    this.tintAlpha,
    this.style,
    this.surfaceStyle = glass.GlassSurfaceStyle.glass,
  }) : _floating = false;

  const GlassPanel.floating({
    super.key,
    required this.child,
    this.radius = 18,
    this.blur = 12,
    this.padding,
    this.tintAlpha,
    this.style,
  }) : surfaceStyle = glass.GlassSurfaceStyle.glass,
       _floating = true;

  double _radiusOf(BuildContext context) =>
      _floating ? radius : MobileVisualTheme.of(context).cardRadius(radius);

  @override
  Widget build(BuildContext context) {
    // Content panels share the independent card preference, including callers
    // that still pass a legacy cardStyle projection. Only floating navigation
    // follows the preset; surfaceStyle.solid remains the explicit dense opt-out.
    if (!_floating) {
      return AppCard(
        style: SurfaceStyle.theme,
        radius: radius,
        surfaceStyle: surfaceStyle,
        padding: padding,
        child: child,
      );
    }
    return withConfigurableBorder(
      context,
      _buildPanel(context),
      radius: BorderRadius.circular(_radiusOf(context)),
    );
  }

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
    final contentGlass = context.select<AppState, String>(
      (state) => state.config.settingsGlassMode,
    );
    final configuredEffect = SurfaceStyle.normalize(style ?? globalEffect);
    final effect =
        !_floating &&
            contentGlass == 'frosted' &&
            configuredEffect == SurfaceStyle.liquid
        ? SurfaceStyle.blur
        : configuredEffect;
    final opaqueFallback = highContrast || accessibility.reduceTransparency;
    final inheritedSolid =
        glass.InheritedGlassSurfaceStyle.maybeOf(context) ==
        glass.GlassSurfaceStyle.solid;
    final glassRequested =
        !inheritedSolid &&
        surfaceStyle == glass.GlassSurfaceStyle.glass &&
        (_floating || contentGlass != 'solid');
    final glassEffect =
        effect == SurfaceStyle.liquid || effect == SurfaceStyle.blur;
    final neutral = MobileVisualTheme.of(context).enabled
        ? AppNeutralSurface.card(brightness)
        : AppDesignTokens.content(brightness);
    final accent = useThemeColor ? harmonizedAccent(scheme, tone) : neutral;
    final panelRadius = _radiusOf(context);
    final shape = glass.LiquidRoundedSuperellipse(borderRadius: panelRadius);
    final br = BorderRadius.circular(panelRadius);
    final content = glass.InheritedGlassSurfaceStyle(
      surfaceStyle: glass.GlassSurfaceStyle.solid,
      child: Builder(
        builder: (context) => Material(
          type: MaterialType.transparency,
          textStyle: DefaultTextStyle.of(context).style,
          child: child,
        ),
      ),
    );

    if (!glassRequested || !glassEffect || opaqueFallback) {
      final themed = !opaqueFallback && effect == SurfaceStyle.theme;
      final base = themed ? accent : neutral;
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
        sigma: sigma,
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
    final rawTint = follow && useThemeColor
        ? themedGlassBase(scheme, tone, true, second: themeColor2)
        : AppDesignTokens.content(brightness);
    final alpha =
        ((tintAlpha ?? (base.glassColor.a * 255)) * opacity * tuning.tintScale)
            .round()
            .clamp(0, 255);
    final settings = base.copyWith(
      blur: sigma,
      glassColor: rawTint.withAlpha(alpha),
      lightIntensity: base.lightIntensity * tuning.highlight,
      lightAngle: base.lightAngle + tuning.lightPos * 3.141592653589793,
      rimLight: base.rimLight * tuning.edge,
      rimShade: base.rimShade * tuning.edge,
    );
    return ReadingGlassSurface(
      radius: panelRadius,
      padding: padding ?? EdgeInsets.zero,
      settings: settings,
      highlight: tuning.highlight,
      child: content,
    );
  }
}

/// A sheet handle painted inside its readable material instead of on the scrim.
/// The owning BottomSheet retains its normal drag-to-dismiss gesture.
class GlassSheetDragHandle extends StatelessWidget {
  const GlassSheetDragHandle({super.key});

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      height: 48,
      child: Center(
        child: Container(
          width: 36,
          height: 4,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    ),
  );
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

  static double rowHeightOf(
    BuildContext context, {
    double minimum = defaultHeight,
  }) {
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    final textHeight = 20 * scale + 20;
    return minimum > textHeight ? minimum : textHeight;
  }

  /// Clearance for an immersive title bar without a center input.
  static double extentOf(BuildContext context) => 12 + rowHeightOf(context) + 4;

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
    final rowHeight = rowHeightOf(context, minimum: height);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stacked =
              center != null &&
              constraints.maxWidth < 640 * textScale.clamp(1.0, 1.5);
          final sideWidth = constraints.maxWidth / 4;
          final titleMinWidth = 88 * textScale.clamp(1.0, 1.5);
          final actionWidth = center != null && !stacked
              ? sideWidth - 4
              : constraints.maxWidth - 16 - titleMinWidth;
          return GlassPanel.floating(
            radius: 18,
            style: menuStyle,
            // Keep both children mounted in the same positions in the tree.
            // Only their insets change at the breakpoint, preserving input
            // focus, selection and query text while resizing the window.
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsetsDirectional.only(start: 12, end: 4),
                  child: SizedBox(
                    height: rowHeight,
                    child: Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: SizedBox(
                              width: center != null && !stacked
                                  ? sideWidth - 12
                                  : null,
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
                          ),
                        ),
                        if (actions.isNotEmpty)
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: actionWidth.clamp(0.0, double.infinity),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: actions,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (center != null)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      stacked ? 8 : sideWidth,
                      stacked ? rowHeight + 4 : 6,
                      stacked ? 8 : sideWidth,
                      stacked ? 8 : 6,
                    ),
                    child: Align(
                      alignment: Alignment.topCenter,
                      heightFactor: 1,
                      child: center,
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
