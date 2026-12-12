import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:material_ui/material_ui.dart';
import 'package:oc_liquid_glass/oc_liquid_glass.dart';
import 'package:provider/provider.dart';

import '../models/models.dart';
import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_neutral_surface.dart';
import '../theme/app_surface_style.dart';
import '../theme/mobile_visual_theme.dart';
import 'desktop_resize_scope.dart';
import 'liquid_glass_fallback.dart';
import 'reading_glass_surface.dart';
import 'wallpaper_background.dart';

export 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassSurfaceStyle;

/// 统一「表面样式」常量（卡片 / 移动端底部菜单栏 / 移动端顶部药丸共用）：
/// - [theme]  跟随主题色（纯色，不透明卡片；设置了主题渐变时显示渐变）
/// - [liquid] 液态玻璃
/// - [blur]   模糊（高斯模糊 + 半透明 surface）
/// - [gray]   灰色（纯色容器色）
class SurfaceStyle {
  static const String theme = 'theme';
  static const String liquid = 'liquid';
  static const String blur = 'blur';
  static const String gray = 'gray';
  static const List<String> all = [theme, liquid, blur, gray];

  /// Maps the persisted legacy `none` value to its opaque theme-colored surface.
  static String normalize(String style) => AppSurfaceTheme.normalize(style);
}

/// Matte Gaussian material shared by frosted cards and functional panels.
/// The reading wash uses the active label colors to preserve contrast while
/// transmitting the blurred backdrop; accessibility can make it opaque.
class MobileSmokeGlassSurface extends StatelessWidget {
  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final double sigma;
  final double opacity;
  final double tintScale;
  final double edge;
  final Color? themeAccent;

  /// Pause background sampling without replacing the input subtree.
  final bool blurEnabled;

  const MobileSmokeGlassSurface({
    super.key,
    required this.child,
    required this.borderRadius,
    required this.sigma,
    required this.opacity,
    required this.tintScale,
    required this.edge,
    this.padding,
    this.themeAccent,
    this.blurEnabled = true,
  });

  /// Resolves a low-saturation smoke tint independent of dynamic theme seeds.
  @visibleForTesting
  static Color tint({
    required Brightness brightness,
    required double opacity,
    required double tintScale,
    Color? themeAccent,
    bool highContrast = false,
    ColorScheme? colorScheme,
  }) {
    final neutral = brightness == Brightness.dark
        ? const Color(0xFF303234)
        : const Color(0xFFF9F9FB);
    final base = themeAccent == null
        ? neutral
        : Color.lerp(neutral, themeAccent.withAlpha(255), 0.045)!;
    final safeOpacity = opacity.isFinite ? opacity.clamp(0.0, 1.0) : 0.0;
    final safeScale = tintScale.isFinite ? tintScale.clamp(0.0, 4.0) : 0.0;
    // Text-heavy floating panels use a regular translucent wash plus local
    // glyph protection, matching cards. Only accessibility forces an opaque fill.
    final preferred =
        (255 *
                (brightness == Brightness.light ? 0.56 : 0.46) *
                safeOpacity *
                safeScale)
            .round();
    return base.withAlpha(highContrast ? 255 : preferred.clamp(72, 196));
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final accessibility = glass.GlassAccessibilityData.of(context);
    final highContrast =
        MediaQuery.highContrastOf(context) || accessibility.reduceTransparency;
    final reduced = mobileGlassEffectsReducedOf(context) || highContrast;
    final blur = reduced ? 0.0 : mobileGlassSigma(sigma);
    final tint = MobileSmokeGlassSurface.tint(
      brightness: brightness,
      opacity: opacity,
      tintScale: tintScale,
      themeAccent: themeAccent,
      highContrast: highContrast,
      colorScheme: Theme.of(context).colorScheme,
    );
    final edgeStrength = edge.isFinite ? edge.clamp(0.0, 2.0) : 0.0;
    final borderAlpha = highContrast ? 0.48 : (0.12 * edgeStrength);
    final borderWidth = highContrast
        ? 1.0
        : (0.65 * edgeStrength).clamp(0.0, 0.9);
    final surface = Container(
      padding: padding,
      decoration: BoxDecoration(color: tint, borderRadius: borderRadius),
      // A visual rim must not change bar height or move the content when the
      // material changes between solid and frosted.
      foregroundDecoration: BoxDecoration(
        borderRadius: borderRadius,
        border: Border.all(
          color: (brightness == Brightness.dark ? Colors.white : Colors.black)
              .withValues(alpha: borderAlpha),
          width: borderWidth,
        ),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(
          shadows: highContrast
              ? const []
              : [
                  Shadow(
                    color: brightness == Brightness.dark
                        ? const Color(0xB3000000)
                        : const Color(0xCCFFFFFF),
                    blurRadius: 3,
                    offset: const Offset(0, 0.5),
                  ),
                ],
        ),
        child: child,
      ),
    );

    return ClipRRect(
      borderRadius: borderRadius,
      child: blur <= 0
          ? surface
          : BackdropFilter(
              enabled: blurEnabled,
              filter: cachedGlassBlur(blur),
              child: surface,
            ),
    );
  }
}

/// 卡片玻璃渲染所需的「配置指纹」：只有它变化时才允许重建
/// OCLiquidGlassGroup/OCLiquidGlass 节点或切换渲染分支，避免无关
/// notify（进度/日志/任务）引起的 shader 重置与整卡重建。
@immutable
class _CardGlassKey {
  final String style;
  final CardMaterial material;
  final bool reduceMotion;
  final double op;
  final int primary;
  final bool useThemeColor;
  final int second;

  /// 「样式 → 设置卡片玻璃」：'solid' 退回主题色实心、'frosted' 改走扁平模糊
  /// （见 AppConfig.settingsGlassMode；历史上是两个互斥布尔，现已合并为单值）
  final String settingsGlass;

  /// 「样式 → 玻璃底色遵循主题色」（玻璃 tint 用主题色而非 surface 灰）
  final bool follow;

  /// 玻璃细节（模糊度 / 通透度 / 高光强度 / 高光位置 / 边缘光）
  final GlassTuning tuning;

  /// 主题色协调度（「跟随主题色」的底色与表面色混合比例）
  final double tone;

  const _CardGlassKey({
    required this.style,
    required this.material,
    required this.reduceMotion,
    required this.op,
    required this.primary,
    required this.useThemeColor,
    required this.second,
    required this.settingsGlass,
    required this.follow,
    required this.tuning,
    required this.tone,
  });

  bool get noGlass => settingsGlass == 'solid';
  bool get frosted => settingsGlass == 'frosted';

  @override
  bool operator ==(Object other) =>
      other is _CardGlassKey &&
      other.style == style &&
      other.material == material &&
      other.reduceMotion == reduceMotion &&
      other.op == op &&
      other.primary == primary &&
      other.useThemeColor == useThemeColor &&
      other.second == second &&
      other.settingsGlass == settingsGlass &&
      other.follow == follow &&
      other.tuning == tuning &&
      other.tone == tone;

  @override
  int get hashCode => Object.hash(
    style,
    material,
    reduceMotion,
    op,
    primary,
    useThemeColor,
    second,
    settingsGlass,
    follow,
    tuning,
    tone,
  );
}

/// 应用统一卡片容器 —— 接管「设置 / 项目 / 处理队列 / 配置库」的卡片样式。
///
/// Follows the independent CardMaterial preference, separately from the global
/// navigation preset. Dense nested content can explicitly request solid; system
/// accessibility takes precedence. Descendants inherit solid to avoid a second lens.
class AppCard extends StatefulWidget {
  final Widget child;

  /// Bounded overlay outside the material renderer cache. It receives the same
  /// reading text protection and ink host as content, without caching navigation.
  final Widget? foreground;

  /// Legacy surface hint retained for existing callers. AppConfig.cardMaterial
  /// selects the actual material; use surfaceStyle.solid for dense nested content.
  final String style;

  /// Allows the configured effect; solid explicitly opts out for nested content.
  final glass.GlassSurfaceStyle surfaceStyle;
  final double radius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;

  /// 可选点击回调（卡片整体可点，如配置库条目）
  final VoidCallback? onTap;

  /// Isolate expensive, stable content without caching the live glass shell.
  /// Opt in only after profiling: an extra layer can itself consume memory.
  final bool isolateContent;

  const AppCard({
    super.key,
    required this.child,
    required this.style,
    this.foreground,
    this.radius = AppDesignTokens.cardRadius,
    this.surfaceStyle = glass.GlassSurfaceStyle.glass,
    this.padding,
    this.margin,
    this.onTap,
    this.isolateContent = false,
  });

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _focused = false;
  final _contentKey = GlobalKey();

  /// 无壁纸作用域时的占位 notifier（恒 null → 玻璃走原 BackdropFilter 路径）。
  static final ValueNotifier<WallpaperWindow?> _noWindow = ValueNotifier(null);

  // 液态玻璃 settings 不在本文件硬编码：统一使用 liquid_glass_fallback 的
  // kLiquidGlassSettings（全应用唯一一份 const 基准实例，与底部导航/药丸同源）
  // —— 每次 build 新建实例会触发 shader uniform 重置（移动端表现为液态玻璃
  //「来回跳跃」闪烁），因此这里绝不能另写一份 settings。
  static _CardGlassKey _keyOf(AppState s) {
    final c = s.config;
    final material = c.cardMaterial;
    return _CardGlassKey(
      style: material.surfaceStyle,
      material: material,
      reduceMotion: c.disableAnimations,
      op: c.cardOpacity,
      primary: material.followsTheme ? c.themeColor : 0,
      useThemeColor: material.followsTheme && c.useThemeColor,
      second: material.followsTheme ? c.themeColor2 : -1,
      // Presets rewrite the old settings/tuning fields. Cards own their material.
      settingsGlass: 'follow',
      follow: material.followsTheme,
      tuning: GlassTuning(
        blur: material.blurSigma,
        clarity: material.isClear ? 0.9 : 0.45,
        highlight: material.isLiquid ? 1 : 0,
        edge: material.isLiquid ? 1 : 0.5,
      ),
      tone: material.followsTheme ? c.themeTone : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // widget.style is a legacy compatibility hint. The independent, persisted
    // cardMaterial is authoritative; navigation and menus retain their styles.
    final key = context.select<AppState, _CardGlassKey>(_keyOf);
    final style = key.style;
    final clearGlass = key.material.isClear;
    // 模糊 σ 与「是否走 shader」统一来自 liquid_glass_fallback（各调用点固定 σ +
    // 桌面端 ≤8 钳制；PC 端默认不走 shader，见 gpuGlassEnabledOf）。
    final op = key.op.clamp(0.0, 1.0);
    // ZeroUI（Miuix）下整体放大一档圆角：这是主题切换时最直观的可见差异，
    // 光靠中性表面（暗色只差几个 RGB 点）用户会以为「切了没反应」。
    final radius = MobileVisualTheme.of(context).cardRadius(widget.radius);
    final br = BorderRadius.circular(radius);
    // 主题渐变（起色→止色）只属于「跟随主题色」卡片：
    // - theme 卡：纯色变渐变；
    // - 桌面端 liquid 玻璃：用 themeGrad 给体感渐变染色（下方分支）。
    // 关键修复：此前渐变与样式无关——渐变主题（themeColor2 >= 0）下选
    // 「灰色」，卡片被渲染成 alpha 255 的主题渐变色，亮度极高、非常刺眼，
    // 且与「灰色 = 纯灰容器色」的语义冲突。灰色卡现在永远纯灰。
    final themeGrad = key.useThemeColor && key.second >= 0
        ? <Color>[Color(key.primary), Color(key.second)]
        : null;
    // ── 「设置 → 样式」里各开关在本组件内的落地（见下方分支）──
    // * settingsGlass='solid'   「不使用卡片玻璃效果」→ 玻璃样式退回主题色实心；
    // * settingsGlass='frosted' 「设置卡片以毛玻璃展示」→ 液态玻璃改用扁平高斯模糊；
    // * follow                  「玻璃底色遵循主题色」→ 玻璃 tint 用主题色而非 surface 灰；
    // * tuning                  模糊度 / 通透度 / 高光强度与位置 / 边缘光（见 GlassTuning）。
    // solid / frosted 默认关闭、follow 默认关闭、tuning 默认值为「不改观感」。
    final bool glassStyle =
        style == SurfaceStyle.liquid || style == SurfaceStyle.blur;
    final highContrast = MediaQuery.highContrastOf(context);
    final accessibility = glass.GlassAccessibilityData.of(context);
    final opaqueFallback = highContrast || accessibility.reduceTransparency;
    final reduceMotion =
        key.reduceMotion ||
        MediaQuery.disableAnimationsOf(context) ||
        accessibility.reduceMotion;
    final inheritedSolid =
        glass.InheritedGlassSurfaceStyle.maybeOf(context) ==
        glass.GlassSurfaceStyle.solid;
    final bool solidStyle =
        inheritedSolid ||
        widget.surfaceStyle == glass.GlassSurfaceStyle.solid ||
        !glassStyle ||
        key.noGlass ||
        opaqueFallback;
    // GPU shader 判定无条件调用（内部是 context.select，不能写进 || 短路里，
    // 见 gpuGlassEnabledOf 注释）。
    final gpuEnabled = gpuGlassEnabledOf(context);
    final bool gpuGlass =
        style == SurfaceStyle.liquid && gpuEnabled && !reduceMotion;
    // 「跟随主题色」的底色：直接铺 scheme.primary 在暗色主题下是 tone 80 的
    // 高亮色，非常刺眼（用户反馈「选择主题色又很亮」）。改为按 themeTone 与
    // 表面色混合后的协调色（默认 0.45）。
    final Color accent = key.useThemeColor
        ? Color.lerp(
            AppDesignTokens.content(scheme.brightness),
            scheme.primaryContainer,
            0.62,
          )!
        : AppNeutralSurface.card(scheme.brightness);
    // Opaque content remains neutral; only the explicit theme / gray choices
    // affect its color. Disabling content glass never adds an accent gradient.
    final neutralContent = MobileVisualTheme.of(context).enabled
        ? AppNeutralSurface.card(scheme.brightness)
        : AppDesignTokens.content(scheme.brightness);
    final Color solidBase = !opaqueFallback && style == SurfaceStyle.theme
        ? accent
        : neutralContent;
    // Gradients belong only to explicit theme cards or opt-in tinted glass.
    final grad =
        !opaqueFallback &&
            key.useThemeColor &&
            (style == SurfaceStyle.theme || (!solidStyle && key.follow)) &&
            themeGrad != null
        ? harmonizedAccentGradient(
            scheme,
            themeGrad,
            key.tone,
          ).map((color) => Color.lerp(neutralContent, color, 0.36)!).toList()
        : null;
    // A glass wash is neutral. Wallpaper colour is transmitted by the backdrop,
    // not painted into the film from the theme seed or accent gradient.
    final liquidMaterial = style == SurfaceStyle.liquid && !key.frosted;
    final Color glassBase = clearGlass
        ? (isDark ? const Color(0xFFF2F5FF) : Colors.white)
        : neutralContent;
    // Do not enforce worst-case black/white wallpaper contrast by making the
    // entire material opaque. Text receives local edge protection; accessibility
    // requests still use the opaque path above. The four materials remain distinct.
    int readingAlpha(double preferred) => clearGlass
        ? preferred.round().clamp(3, 22)
        : liquidMaterial
        ? preferred.round().clamp(44, 176)
        : preferred.round().clamp(108, 196);
    Color readingGradient(Color color, int alpha) => Color.lerp(
      glassBase,
      color,
      0.24,
    )!.withAlpha(readingAlpha(alpha.toDouble()));

    // 通透度 → 各处基准 alpha 的等比缩放（默认 1.0，即观感不变）。
    final double tScale = key.tuning.tintScale;
    final GlassTuning tuning = key.tuning;
    final double sigma = effectiveGlassSigma(tuning.blur);
    // Match the visible sheen in wallpaper and live-backdrop fallbacks. Keep
    // reflections at the contour without washing out the content area.
    final cardOptics = GlassTuning(
      blur: tuning.blur,
      clarity: tuning.clarity,
      highlight: tuning.highlight * 0.45,
      lightPos: tuning.lightPos,
      edge: tuning.edge * 0.8,
    );
    // 边缘光 → 描边的透明度/线宽（基准 1.0 时与改动前一致）。
    final edgeWhite = edgeBorder(isDark ? 0.12 : 0.18, 0.7, tuning.edge);
    // 液态玻璃回退分支的描边基准（alpha 0.14/0.28、宽 1）与之不同，单独算。
    final edgeLiquid = edgeBorder(isDark ? 0.14 : 0.28, 1.0, tuning.edge);
    // 卡片内放一层透明 Material 作为 ink 宿主：纯色/模糊表面有背景色，
    // 内部 ListTile/SwitchListTile 的水波纹与选中底色必须画在「卡片之上」
    // 才会可见（否则画在页面 Material 上被卡片背景遮住，并触发
    // Flutter「ListTile background may be invisible」错误）。
    final readingTextStyle = TextStyle(
      shadows: solidStyle
          ? const []
          : [
              Shadow(
                color: isDark
                    ? const Color(0xB3000000)
                    : const Color(0xCCFFFFFF),
                blurRadius: 3,
                offset: const Offset(0, 0.5),
              ),
              Shadow(
                color: isDark
                    ? const Color(0x80000000)
                    : const Color(0x99FFFFFF),
                blurRadius: 0.8,
              ),
            ],
    );
    final stableChild = KeyedSubtree(key: _contentKey, child: widget.child);
    final content = glass.InheritedGlassSurfaceStyle(
      surfaceStyle: glass.GlassSurfaceStyle.solid,
      child: DefaultTextStyle.merge(
        // Protect letter edges locally instead of obscuring all background detail.
        style: readingTextStyle,
        child: widget.isolateContent
            ? RepaintBoundary(child: stableChild)
            : stableChild,
      ),
    );
    final inner = Material(
      type: MaterialType.transparency,
      child: widget.onTap == null
          ? content
          : ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: isMobilePlatform
                    ? AppDesignTokens.minimumTouchTarget
                    : AppDesignTokens.minimumPointerTarget,
                minHeight: isMobilePlatform
                    ? AppDesignTokens.minimumTouchTarget
                    : AppDesignTokens.minimumPointerTarget,
              ),
              child: InkWell(
                onTap: widget.onTap,
                onFocusChange: (focused) {
                  if (_focused != focused) setState(() => _focused = focused);
                },
                borderRadius: br,
                child: Padding(
                  padding: widget.padding ?? EdgeInsets.zero,
                  child: content,
                ),
              ),
            ),
    );

    Widget core;
    if (clearGlass && !solidStyle) {
      // Transparent cards and top bars share the existing clear reading lens.
      // It owns the wash and rim, without a second dark gradient or wallpaper
      // window painted over the live surface.
      final preset = isDark
          ? glass.LiquidGlassSettings.ios27Dark
          : glass.LiquidGlassSettings.ios27Light;
      final inherited = glass.GlassThemeData.of(context).settingsFor(context);
      final base = inherited?.applyTo(preset) ?? preset;
      core = ReadingGlassSurface(
        radius: radius,
        padding: widget.onTap == null
            ? widget.padding ?? EdgeInsets.zero
            : EdgeInsets.zero,
        settings: base.copyWith(
          blur: sigma,
          glassColor: AppDesignTokens.content(scheme.brightness).withAlpha(
            (base.glassColor.a * 255 * op * tScale).round().clamp(0, 255),
          ),
          lightIntensity: base.lightIntensity * tuning.highlight,
          rimLight: base.rimLight * tuning.edge,
        ),
        highlight: tuning.highlight,
        child: inner,
      );
    } else if (isMobilePlatform && !solidStyle) {
      final padding = widget.onTap == null ? widget.padding : null;
      final reducedEffects = mobileGlassEffectsReducedOf(context);
      final highContrast = MediaQuery.highContrastOf(context);
      final liquidCard = style == SurfaceStyle.liquid && !key.frosted;
      if (liquidCard && (highContrast || reducedEffects)) {
        // Contrast/transparency preferences retain a readable static surface.
        core = MobileSmokeGlassSurface(
          borderRadius: br,
          padding: padding,
          sigma: mobileGlassSigma(tuning.blur, max: kMobileCardGlassMaxSigma),
          opacity: op,
          tintScale: tScale,
          edge: tuning.edge,
          themeAccent: key.useThemeColor && key.follow ? accent : null,
          child: inner,
        );
      } else if (liquidCard) {
        // Static wallpaper uses a shared blur plus a narrow refractive rim.
        // Without it, supported backends refract the live scene via the shader.
        final blur = mobileGlassSigma(
          tuning.blur,
          max: kMobileCardGlassMaxSigma,
        );
        final alphaTop =
            (readingAlpha((isDark ? 74.0 : 96.0) * op * tScale) + 10).clamp(
              0,
              255,
            );
        final alphaBot = readingAlpha((isDark ? 38.0 : 56.0) * op * tScale);
        final top = glassBase.withAlpha(alphaTop);
        final bot = glassBase.withAlpha(alphaBot);
        final body = Container(
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [top, Color.lerp(top, bot, 0.55)!, bot],
              stops: const [0.0, 0.55, 1.0],
            ),
            border: Border.all(
              color: Colors.white.withValues(alpha: edgeLiquid.alpha),
              width: edgeLiquid.width,
            ),
          ),
          child: inner,
        );
        final painted = CustomPaint(
          foregroundPainter: LiquidGlassPainter(
            borderRadius: br,
            opacity: op,
            highlight: cardOptics.highlight,
            lightPos: tuning.lightPos,
            edge: cardOptics.edge,
          ),
          child: body,
        );
        // 性能：设了壁纸时复用进程级「预模糊壁纸」开窗（一次 drawImageRect），
        // 滚动中不再每卡每帧跑一次实时 BackdropFilter；预模糊图未就绪 /
        // 无壁纸时才回退实时模糊。
        final win = WallpaperWindowScope.maybeOf(context);
        core = ValueListenableBuilder<WallpaperWindow?>(
          valueListenable: win ?? _noWindow,
          child: painted,
          builder: (ctx, w, painted) {
            if (w != null) {
              return ClipRRect(
                borderRadius: br,
                child: _WallpaperWindow(
                  painter: _WallpaperWindowPainter(
                    image: w.image,
                    blurred: w.blurSigma == blur && blur > 0 ? w.blurred : null,
                    screen: w.screen,
                    overlay: w.overlayColor,
                    sigma: blur,
                    borderRadius: br,
                    refraction: reduceMotion ? 0 : op,
                  ),
                  child: painted,
                ),
              );
            }
            // With no static wallpaper, Impeller can refract the live scene.
            // The old early mobile branch made the shared GPU branch unreachable.
            if (gpuGlass) {
              return OCLiquidGlassGroup(
                settings: liquidGlassSettingsFor(tuning),
                child: OCLiquidGlass(
                  borderRadius: radius,
                  color: Colors.transparent,
                  child: ClipRRect(borderRadius: br, child: painted!),
                ),
              );
            }
            return ClipRRect(
              borderRadius: br,
              child: blur <= 0
                  ? painted!
                  : BackdropFilter(
                      filter: cachedGlassBlur(blur),
                      child: painted!,
                    ),
            );
          },
        );
      } else {
        // Mobile blur / frosted cards: matte smoke glass for readability & perf.
        core = MobileSmokeGlassSurface(
          borderRadius: br,
          padding: padding,
          sigma: mobileGlassSigma(tuning.blur, max: kMobileCardGlassMaxSigma),
          opacity: op,
          tintScale: tScale,
          edge: tuning.edge,
          themeAccent: key.useThemeColor && key.follow ? accent : null,
          child: inner,
        );
      }
    } else if (solidStyle) {
      // Explicit solid is essential: the library's 1.x default is glass. It
      // also tells nested input wells to stay solid instead of adding a lens.
      core = glass.GlassContainer.card(
        surfaceStyle: glass.GlassSurfaceStyle.solid,
        color: grad == null ? solidBase.withAlpha(255) : Colors.transparent,
        shape: glass.LiquidRoundedSuperellipse(borderRadius: radius),
        padding: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: Container(
          padding: widget.onTap == null ? widget.padding : null,
          decoration: BoxDecoration(
            gradient: grad == null
                ? null
                : LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: grad.map((c) => c.withAlpha(255)).toList(),
                  ),
            borderRadius: br,
          ),
          // Keep this decoration mounted: inserting it only on focus would
          // reparent the InkWell, detach its FocusNode and lose keyboard input.
          foregroundDecoration: BoxDecoration(
            borderRadius: br,
            border: _focused || highContrast
                ? Border.all(
                    color: _focused
                        ? scheme.primary
                        : AppDesignTokens.separator(
                            scheme.brightness,
                            highContrast: true,
                          ),
                    width: _focused ? 2 : 1,
                  )
                : null,
          ),
          child: inner,
        ),
      );
    } else {
      // ── 玻璃分支：优先「壁纸开窗」绑定渲染 ──
      // 卡片不再实时采样合成场景（滚动中引擎 backdrop 采样滞后一帧 →
      // 玻璃与背景「图层分离」），而是 paint 时按当前帧的变换把静态
      // 壁纸直接画进卡片 —— 合成时从卡片映射到壁纸作用域，跨越滚动和
      // 重绘层，保持同帧对齐。壁纸源不可用（无壁纸 / 未加载完）时
      // 回退到下方原 BackdropFilter / shader 路径。
      final win = WallpaperWindowScope.maybeOf(context);
      final resizing = DesktopResizeScope.isResizingOf(context);
      core = ValueListenableBuilder<WallpaperWindow?>(
        valueListenable: win ?? _noWindow,
        builder: (ctx, w, _) {
          if (w != null) {
            final bool blurLike = style == SurfaceStyle.blur || key.frosted;
            final Color? tint;
            final Gradient? tintGrad;
            final Border border;
            // 阴影必须与下方各回退分支逐项对齐：此前开窗分支直接
            // 从 ClipRRect 开始、没有阴影，导致「设了壁纸的用户」
            // 液态玻璃卡比无壁纸时扁平一块（两条路径观感不一致）。
            final BoxShadow? shadow;
            if (blurLike) {
              // Frosted material is matte: uniform tint, no lens or specular rim.
              tint = glassBase.withAlpha(
                readingAlpha((isDark ? 116.0 : 142.0) * op * tScale),
              );
              tintGrad = null;
              shadow = BoxShadow(
                color: Colors.black.withAlpha(isDark ? 28 : 12),
                blurRadius: 12,
                offset: const Offset(0, 3),
              );
              border = Border.all(
                color: Colors.white.withValues(
                  alpha: (isDark ? 0.07 : 0.12) * op,
                ),
                width: 0.6,
              );
            } else if (gpuGlass) {
              tint = glassBase.withAlpha(
                readingAlpha(op * (isDark ? 100.0 : 128.0) * tScale),
              );
              tintGrad = null;
              // 与 OCLiquidGlass(shadow:) 同参数。
              shadow = BoxShadow(
                color: Colors.black.withAlpha(isDark ? 40 : 18),
                blurRadius: 16,
                offset: const Offset(0, 4),
              );
              border = Border.all(
                color: Colors.white.withValues(alpha: edgeWhite.alpha),
                width: edgeWhite.width,
              );
            } else {
              tint = null;
              final alphaTop = readingAlpha(
                (isDark ? 96.0 : 118.0) * op * tScale,
              );
              final alphaBot = readingAlpha(
                (isDark ? 46.0 : 62.0) * op * tScale,
              );
              tintGrad = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: grad != null
                    ? [
                        readingGradient(grad.first, alphaTop),
                        readingGradient(grad.last, alphaBot),
                      ]
                    : [
                        glassBase.withAlpha(alphaTop),
                        glassBase.withAlpha((alphaTop + alphaBot) ~/ 2),
                        glassBase.withAlpha(alphaBot),
                      ],
                stops: grad == null ? const [0.0, 0.55, 1.0] : null,
              );
              // 与 LiquidGlassBackdrop(shadow:) 同参数。
              shadow = BoxShadow(
                color: Colors.black.withAlpha(isDark ? 40 : 18),
                blurRadius: 16,
                offset: const Offset(0, 4),
              );
              border = Border.all(
                color: Colors.white.withValues(alpha: edgeLiquid.alpha),
                width: edgeLiquid.width,
              );
            }
            final Widget glassSurface = ClipRRect(
              borderRadius: br,
              child: _WallpaperWindow(
                painter: resizing
                    ? null
                    : _WallpaperWindowPainter(
                        image: w.image,
                        // Cache one blurred wallpaper for all glass cards.
                        blurred: w.blurSigma == sigma ? w.blurred : null,
                        screen: w.screen,
                        overlay: w.overlayColor,
                        sigma: sigma,
                        borderRadius: br,
                        refraction: blurLike || reduceMotion ? 0 : op,
                      ),
                child: CustomPaint(
                  foregroundPainter: blurLike || resizing
                      ? null
                      : LiquidGlassPainter(
                          borderRadius: br,
                          opacity: op,
                          highlight: cardOptics.highlight,
                          lightPos: tuning.lightPos,
                          edge: cardOptics.edge,
                        ),
                  child: Container(
                    padding: widget.onTap == null ? widget.padding : null,
                    decoration: BoxDecoration(
                      borderRadius: br,
                      color: tint,
                      gradient: tintGrad,
                      border: border,
                    ),
                    child: inner,
                  ),
                ),
              ),
            );
            // Keep the shadow outside the rounded clip. The wallpaper layer
            // updates its geometry at composition, even inside cached content.
            return DecoratedBox(
              decoration: BoxDecoration(borderRadius: br, boxShadow: [shadow]),
              child: glassSurface,
            );
          }
          // ── 回退：无壁纸源时沿用原玻璃路径 ──
          if (style == SurfaceStyle.blur || key.frosted) {
            // 扁平高斯模糊：卡片样式为「模糊」，或「设置卡片以毛玻璃展示」
            // （后者把「液态玻璃」也改成扁平模糊，长列表更易读）。
            // σ 与 tint 分别由「玻璃细节」的模糊度 / 通透度控制（默认观感不变）。
            // BackdropFilter 外层不包 RepaintBoundary（Skia 缓存导致玻璃与背景脱节）
            final alpha = readingAlpha((isDark ? 116.0 : 142.0) * op * tScale);
            return DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: br,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withAlpha(isDark ? 28 : 12),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: br,
                child: BackdropFilter(
                  enabled: !resizing && sigma > 0,
                  filter: cachedGlassBlur(sigma),
                  child: Container(
                    padding: widget.onTap == null ? widget.padding : null,
                    decoration: BoxDecoration(
                      borderRadius: br,
                      color: glassBase.withAlpha(alpha),
                      border: Border.all(
                        color: Colors.white.withValues(
                          alpha: (isDark ? 0.07 : 0.12) * op,
                        ),
                        width: 0.6,
                      ),
                    ),
                    child: inner,
                  ),
                ),
              ),
            );
          } else if (gpuGlass) {
            // 液态玻璃：oc_liquid_glass GPU shader（与底部导航/药丸一致）。
            // 走 shader 的条件 = 引擎支持（Impeller）且（移动端 || 设置里显式开启 PC GPU
            // 玻璃）；桌面默认关闭：shader backdrop 的纹理取向/坐标空间在桌面后端不一致
            // （用户反馈「PC 玻璃背景倒置且不是壁纸」），关闭后落到下方统一回退。
            // Impeller 不可用时（Windows 默认 Skia，部分安卓低端机也回退 Skia）同样
            // 落入回退，避免 shader backdrop 被整体跳过、玻璃整块消失。
            // OCLiquidGlass 自身接收 color=tint；inner 只保留边框，避免双重染色。
            // tint 基色随「玻璃底色遵循主题色」切换（glassBase）；透明度随通透度缩放。
            final tint = glassBase.withAlpha(
              readingAlpha(op * (isDark ? 100.0 : 128.0) * tScale),
            );
            final glassKey = ValueKey<_CardGlassKey>(key);
            final innerKey = ValueKey<String>('${key.hashCode}_appcard_inner');
            return RepaintBoundary(
              child: OCLiquidGlassGroup(
                key: glassKey,
                // 参数化的 settings（带实例缓存，参数不变时复用同一对象，
                // 避免每次 build 重新下发 uniform 造成液态玻璃「来回跳跃」）。
                settings: liquidGlassSettingsFor(tuning),
                child: OCLiquidGlass(
                  key: innerKey,
                  borderRadius: radius,
                  color: tint,
                  shadow: BoxShadow(
                    color: Colors.black.withAlpha(isDark ? 40 : 18),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                  child: Container(
                    padding: widget.onTap == null ? widget.padding : null,
                    decoration: BoxDecoration(
                      color: Colors.transparent,
                      borderRadius: br,
                      border: Border.all(
                        color: Colors.white.withValues(alpha: edgeWhite.alpha),
                        width: edgeWhite.width,
                      ),
                    ),
                    child: inner,
                  ),
                ),
              ),
            );
          } else {
            // 液态玻璃回退（无 Impeller）：高斯模糊 + 液态玻璃倒角高光（与
            // GlassPanel liquid 回退一致，不再依赖全局 glassEffect）。
            final alphaTop = readingAlpha(
              (isDark ? 96.0 : 118.0) * op * tScale,
            );
            final alphaBot = readingAlpha((isDark ? 46.0 : 62.0) * op * tScale);
            // BackdropFilter 外层不包 RepaintBoundary（Skia 缓存导致玻璃与背景脱节）
            return LiquidGlassBackdrop(
              borderRadius: br,
              // σ 由「玻璃细节 → 模糊度」控制（桌面端由 effectiveGlassSigma 钳制）
              sigma: sigma,
              opacity: op,
              tuning: cardOptics,
              shadow: BoxShadow(
                color: Colors.black.withAlpha(isDark ? 40 : 18),
                blurRadius: 16,
                offset: const Offset(0, 4),
              ),
              child: Container(
                padding: widget.onTap == null ? widget.padding : null,
                decoration: BoxDecoration(
                  borderRadius: br,
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: grad != null
                        ? [
                            readingGradient(grad.first, alphaTop),
                            readingGradient(grad.last, alphaBot),
                          ]
                        : [
                            glassBase.withAlpha(alphaTop),
                            glassBase.withAlpha((alphaTop + alphaBot) ~/ 2),
                            glassBase.withAlpha(alphaBot),
                          ],
                    stops: grad == null ? const [0.0, 0.55, 1.0] : null,
                  ),
                  border: Border.all(
                    color: op <= 0.001
                        ? Colors.transparent
                        : Colors.white.withValues(alpha: edgeLiquid.alpha),
                    width: edgeLiquid.width,
                  ),
                ),
                child: inner,
              ),
            );
          }
        },
      );
    }

    // 「样式 → 添加边框」：开启时在卡片表面之上叠一层同圆角描边。
    // 位置在 margin / 点击包装之内：描边严格贴合卡片本体（而非含外边距的外框），
    // 按压由表面上的 ink 绘制；关闭时 withConfigurableBorder 原样返回 core，
    // 零额外层级（不改变布局与像素）。
    final focusedSurface = Container(
      // Keep the wrapper mounted so focus changes never reparent the InkWell.
      foregroundDecoration: BoxDecoration(
        borderRadius: br,
        border: _focused && !solidStyle
            ? Border.all(color: scheme.primary, width: 2)
            : null,
      ),
      child: core,
    );
    Widget result = withConfigurableBorder(context, focusedSurface, radius: br);
    if (widget.foreground != null) {
      result = Stack(
        fit: StackFit.expand,
        children: [
          result,
          Material(
            type: MaterialType.transparency,
            child: DefaultTextStyle.merge(
              style: readingTextStyle,
              child: widget.foreground!,
            ),
          ),
        ],
      );
    }
    if (widget.margin != null) {
      result = Padding(padding: widget.margin!, child: result);
    }
    return result;
  }
}

/// A window that keeps the glass shell local while sampling the wallpaper in
/// its own viewport coordinates. Only the wallpaper gets a separate layer;
/// content, tint, clipping, and highlights keep their existing paint order.
class _WallpaperWindow extends SingleChildRenderObjectWidget {
  const _WallpaperWindow({required this.painter, required super.child});

  final _WallpaperWindowPainter? painter;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderWallpaperWindow(painter);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderWallpaperWindow renderObject,
  ) {
    renderObject.painter = painter;
  }
}

class _RenderWallpaperWindow extends RenderProxyBox {
  _RenderWallpaperWindow(this._painter);
  final _windowLayer = LayerHandle<_WallpaperWindowLayer>();
  _WallpaperWindowPainter? _painter;

  set painter(_WallpaperWindowPainter? value) {
    final old = _painter;
    _painter = value;
    if (old == null || value == null || value.shouldRepaint(old)) {
      markNeedsPaint();
    }
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_painter != null && !size.isEmpty) {
      final window = _windowLayer.layer ??= _WallpaperWindowLayer(this);
      window.offset = offset;
      context.addLayer(window);
    }
    super.paint(context, offset);
  }

  @override
  void dispose() {
    _windowLayer.layer = null;
    super.dispose();
  }
}

/// Recompute geometry when a scene is actually composed, even if an ancestor
/// repaint boundary only moved its retained layer. This does not schedule a
/// frame or repaint the content, and an unchanged mapping reuses its picture.
class _WallpaperWindowLayer extends Layer {
  _WallpaperWindowLayer(this.renderObject);

  final _RenderWallpaperWindow renderObject;
  Offset offset = Offset.zero;
  Matrix4? _transform;
  Size? _size;
  _WallpaperWindowPainter? _painter;
  ui.Picture? _picture;

  @override
  bool get alwaysNeedsAddToScene => true;

  @override
  void addToScene(ui.SceneBuilder builder) {
    if (!renderObject.attached || !renderObject.hasSize) return;
    final viewport = WallpaperWindowScope.renderViewportOf(renderObject);
    final painter = renderObject._painter;
    if (viewport == null || !viewport.attached || painter == null) return;
    final transform = renderObject.getTransformTo(viewport);
    final size = renderObject.size;
    if (_picture == null ||
        _transform != transform ||
        _size != size ||
        _painter == null ||
        painter.shouldRepaint(_painter!)) {
      final recorder = ui.PictureRecorder();
      painter.paint(Canvas(recorder), size, transform);
      final previous = _picture;
      _picture = recorder.endRecording();
      _transform = transform;
      _size = size;
      _painter = painter;
      previous?.dispose();
    }
    builder.addPicture(offset, _picture!);
  }

  @override
  void dispose() {
    _picture?.dispose();
    _picture = null;
    super.dispose();
  }
}

/// 壁纸开窗画笔：把静态壁纸按「当前帧卡片→屏幕的变换」画进卡片本地坐标，
/// 与背景壁纸逐像素对齐（同一帧、同一变换矩阵光栅化，不存在采样滞后）。
///
/// Geometry comes from the card's render transform to the wallpaper viewport,
/// never the Canvas CTM (which ends at the nearest recording layer). It is
/// resolved during composition so scrolling and ancestor transforms also update
/// windows inside retained RepaintBoundary layers in the same frame. Coordinates
/// and blur sigma stay logical; the root layer applies DPR exactly once.
///
/// 清晰度来源有两条路径，观感一致、开销差一个数量级：
///  - **首选**：用 [blurred]（WallpaperWindowScope 预先离屏渲染好的整屏模糊
///    壁纸），这里只做一次普通 drawImageRect。同一张图被页内所有玻璃卡共享，
///    每帧不再产生任何模糊。
///  - **回退**：没有预模糊图时（无壁纸 / 尚未生成 / 生成失败）在本方法里实时
///    模糊。采样区域限制为卡片可见范围加 3σ 边距，避免每卡过滤整屏。
/// 液态表面额外在 ≤8 逻辑像素的边缘分三圈、四方向偏移采样原始壁纸；
/// 中心保持对齐，文字不参与折射，不生成离屏图像。
///
/// 已知限制：模糊在壁纸图像边界处会向透明衰减（贴屏幕边缘的卡片可能有
/// 极窄的边缘变暗，通常被遮罩色盖住）；背景上若出现壁纸之外的内容
/// （如另一张卡恰好滚到玻璃卡后面），开窗不会把它模糊进来 —— 设置列表
/// 等卡片互不重叠的页面无此问题。
class _WallpaperWindowPainter {
  final ui.Image image;

  /// 预模糊好的整屏壁纸（设备像素尺寸，见 [WallpaperWindow.blurred]）。
  /// 非 null 时不再触发任何模糊。
  final ui.Image? blurred;

  final Size screen;
  final Color overlay;
  final double sigma;
  final BorderRadius borderRadius;

  /// Lens strength; zero for matte blur and high-contrast surfaces.
  final double refraction;

  const _WallpaperWindowPainter({
    required this.image,
    required this.screen,
    required this.overlay,
    required this.sigma,
    required this.borderRadius,
    this.refraction = 0,
    this.blurred,
  });

  void paint(Canvas canvas, Size size, Matrix4 transform) {
    if (size.isEmpty || screen.isEmpty) return;
    if (!transform.storage.every((value) => value.isFinite)) return;
    final inv = Matrix4.tryInvert(transform);
    if (inv == null) return; // 退化变换（行列式为 0）：不存在可绘制区域
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.transform(inv.storage);
    // —— 以下所有坐标都是屏幕逻辑坐标 ——
    final Rect screenRect = Rect.fromLTWH(0, 0, screen.width, screen.height);

    final b = blurred;
    if (b != null) {
      // 预模糊图已按 cover 铺满整屏（物理/半分辨率像素，见
      // WallpaperBlurCache._rebuild），这里把**整张**等比映射到屏幕逻辑矩形
      // 即可 —— drawImageRect 自动完成像素密度换算，与卡外背景逐像素对齐。
      //
      // filterQuality 用 low（双线性）而非 medium：medium 会在引擎侧为源图
      // 额外生成一条 mipmap 链（≈ +1/3 纹理内存），而 mipmap 只在**缩小**
      // 采样时才有意义 —— 这里源图 ≤ 屏幕设备像素、目标是整屏，属于放大
      // 或 1:1，mipmap 永远用不到，纯粹白占显存。
      canvas.drawImageRect(
        b,
        Rect.fromLTWH(0, 0, b.width.toDouble(), b.height.toDouble()),
        screenRect,
        Paint()..filterQuality = FilterQuality.low,
      );
    } else {
      final iw = image.width.toDouble();
      final ih = image.height.toDouble();
      // 与 BoxFit.cover 一致：等比铺满整屏、居中裁切（逻辑空间）。
      final scale = math.max(screen.width / iw, screen.height / ih);
      final cover = Rect.fromLTWH(
        (screen.width - iw * scale) / 2,
        (screen.height - ih * scale) / 2,
        iw * scale,
        ih * scale,
      );
      // 实时模糊回退路径（预模糊图尚未就绪 / 生成失败）：σ 走进程级缓存，
      // 避免滚动时每帧每卡新建一份持有 native handle 的 ImageFilter。
      //
      // [FIX 开窗DPR] σ 用**逻辑**值、不乘 DPR：ImageFilter 的 σ 作用于当前
      // 画布坐标系，而这里的坐标系就是逻辑根空间（与 BackdropFilter 拿到的
      // 采样空间一致），与设置里其它玻璃路径同一语义。
      final p = Paint()
        ..imageFilter = cachedGlassBlur(sigma)
        // 此处是放大采样，low 足够且不生成 mipmap。
        ..filterQuality = FilterQuality.low;
      // Bound the temporary blur to this card (plus its sampling gutter),
      // rather than filtering an entire wallpaper while the cache is pending.
      final visible = MatrixUtils.transformRect(
        transform,
        Offset.zero & size,
      ).inflate(3 * sigma).intersect(screenRect);
      if (!visible.isEmpty) {
        final source = Rect.fromLTRB(
          (visible.left - cover.left) / scale,
          (visible.top - cover.top) / scale,
          (visible.right - cover.left) / scale,
          (visible.bottom - cover.top) / scale,
        );
        canvas.drawImageRect(image, source, visible, p);
      }
    }
    if (overlay.a > 0) {
      // 遮罩同样画在逻辑空间，与卡外背景叠的那层逐像素一致
      canvas.drawRect(screenRect, Paint()..color = overlay);
    }
    canvas.restore();
    _paintRefraction(canvas, size, inv);
  }

  /// Reuses the original image only within a narrow, three-step meniscus.
  /// The center stays registered to the wallpaper; no child is transformed.
  /// Twelve clipped bilinear draws replace texture capture or shader filters.
  void _paintRefraction(Canvas canvas, Size size, Matrix4 inverse) {
    final strength = refraction.clamp(0.0, 1.0);
    if (strength <= 0.001 || size.shortestSide < 24) return;
    final rim = borderRadius.toRRect(Offset.zero & size).scaleRadii();
    final width = math.min(8.0, size.shortestSide * 0.12);
    final iw = image.width.toDouble();
    final ih = image.height.toDouble();
    final scale = math.max(screen.width / iw, screen.height / ih);
    final cover = Rect.fromLTWH(
      (screen.width - iw * scale) / 2,
      (screen.height - ih * scale) / 2,
      iw * scale,
      ih * scale,
    );
    final rect = Offset.zero & size;
    final corners = [
      rect.topLeft,
      rect.topRight,
      rect.bottomRight,
      rect.bottomLeft,
    ];
    const normals = [Offset(0, 1), Offset(-1, 0), Offset(0, -1), Offset(1, 0)];
    final paint = Paint()..filterQuality = FilterQuality.low;
    for (var band = 0; band < 3; band++) {
      final fraction = 1 - band / 3;
      final ring = Path()
        ..fillType = PathFillType.evenOdd
        ..addRRect(rim.deflate(width * band / 3))
        ..addRRect(rim.deflate(width * (band + 1) / 3));
      // Applying the same wallpaper overlay to each sample preserves the
      // background's configured brightness, including very dark wallpapers.
      final alpha = strength * fraction * 0.72;
      final overlayAlpha = overlay.a * alpha;
      paint.color = Colors.white.withValues(
        alpha: alpha * (1 - overlay.a) / (1 - overlayAlpha),
      );
      for (var side = 0; side < 4; side++) {
        final sector = Path()
          ..moveTo(rect.center.dx, rect.center.dy)
          ..lineTo(corners[side].dx, corners[side].dy)
          ..lineTo(corners[(side + 1) % 4].dx, corners[(side + 1) % 4].dy)
          ..close();
        canvas.save();
        canvas.clipPath(ring);
        canvas.clipPath(sector, doAntiAlias: false);
        final offset = normals[side] * (5 * fraction * fraction);
        // Clip in card coordinates first, then shift the screen-aligned
        // image by a local normal. Rotation/scale do not displace the center.
        canvas.translate(offset.dx, offset.dy);
        canvas.transform(inverse.storage);
        canvas.drawImageRect(image, Rect.fromLTWH(0, 0, iw, ih), cover, paint);
        if (overlay.a > 0) {
          canvas.drawRect(
            cover,
            Paint()..color = overlay.withValues(alpha: overlay.a * alpha),
          );
        }
        canvas.restore();
      }
    }
  }

  bool shouldRepaint(_WallpaperWindowPainter old) =>
      old.image != image ||
      // 预模糊图换成新的（含 null → 非 null）必须重绘，否则会停留在老清晰度
      old.blurred != blurred ||
      old.screen != screen ||
      old.overlay != overlay ||
      old.sigma != sigma ||
      old.borderRadius != borderRadius ||
      old.refraction != refraction;
}
