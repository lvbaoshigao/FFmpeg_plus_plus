import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
// cachedGlassBlur：轨道玻璃的 σ 走进程级实例缓存（避免设置页里几十个滑块
// 各自在每帧 build 时新建一份持有 native handle 的 ImageFilter）；
// effectiveGlassSigma：桌面端的 σ 上限钳制。
import 'desktop_resize_scope.dart';
import 'liquid_glass_fallback.dart'
    show
        cachedGlassBlur,
        effectiveGlassSigma,
        mobileGlassEffectsReducedOf,
        mobileGlassSigma,
        neutralGray;
import 'polygon_morph_loader.dart';

// ═══════════════════════════════════════════
// 统一滑块 / 进度条（全应用唯一来源）
// ═══════════════════════════════════════════
//
// 为什么要有这个文件：
// 之前各页面直接 new `Slider` / `RangeSlider` / `LinearProgressIndicator`，于是同一个
// 应用里出现了三种轨道高度、两套配色（有的页面自己拼 `SliderThemeData`，有的用
// framework 默认），甚至同一个屏幕里上下两个滑动条高度都不一样。这里把
// 「轨道 + 填充 + 拖动反馈 + 数值动画」固化成唯一实现，各页面只传数据
// （value/min/max/onChanged），不再各自拼主题。
//
// ★ 统一规格（2026-09-14 改版 —— 用户提供参考图：粗胶囊 + 实心填充 + 玻璃留空，
//   并明确要求「此改动包括滑动条和进度条」）：
// - 轨道：高 [kAppTrackHeight] 的**胶囊**（两端全圆角，圆角 = 高度 / 2），
//   左右各留 [_kTrackInsetX]；未填充与已填充段同高（不再有 M3 的
//   `additionalActiveTrackHeight = 2`，否则两段对不齐）；
// - 已填充段（= 参考图里的黑色部分）= **主题色实心胶囊**，宽度 = 当前值比例 ×
//   轨道宽。`AppSlider.color` 仍可覆盖它（字幕编辑器的色相/饱和度/亮度条）；
// - 清晰的甜甜圈环是 thumb，颜色取全局黑白灰主题，不随自定义轨道色变化；
//   交互命中区域保持至少 44 dp，不再绘制额外按下光晕；
// - 未填充段（= 参考图里的白色部分）= **高斯模糊玻璃**
//   （[AppTrackGlass]：BackdropFilter + 极淡底色 + 细描边，形状同为胶囊）。
//   玻璃必须由 widget 层绘制 —— CustomPainter 的 canvas 无法创建 backdrop
//   滤镜层，所以 trackShape 只画填充段，未填充段的颜色传透明
//   （见 [_appSliderTheme] 的 `glassTrack`）。
//
// 为什么用 SliderTheme 包住 framework 的 Slider，而不是从头自绘：
// framework 的 Slider/RangeSlider 已经处理好了命中区域、拖拽与键盘交互、divisions
// 吸附、数值气泡（label）、RTL 镜像、Semantics 无障碍、拖动去抖等细节；自绘必须
// 重新实现这些且极易引入行为回归。这里只替换「轨道形状 / thumb 形状 / 配色」
// 这几处纯外观插槽，其余行为完全沿用 framework。
//
// 唯一自绘的是 [AppProgressBar]：CustomPainter 统一掌控圆角轨道、环形进度尾部
// 和不确定态的简洁运动，避免 SDK 版本或主题差异改变进度条的形状与节奏。

/// 统一轨道高度 —— **胶囊**（两端全圆角）。
///
/// 滑动条与进度条共用：用户要求「滑动条和进度条」统一成参考图那种粗胶囊。
/// 想整体调粗细只改这一个值（`AppProgressBar.height` 与各进度条的 height 都取它）。
const double kAppTrackHeight = 16;

/// [AppSlider.compact] 模式的轨道高度（密集表单）。
const double kAppCompactTrackHeight = 11;

/// 胶囊左右各留出的空隙；两侧额外空间容纳 thumb 和对称视觉边距。
const double _kTrackInsetX = 2;

/// 留空段玻璃的高斯模糊 σ。轨道只有十几 px 高，小 σ 足够且便宜。
const double _kTrackGlassSigma = 9;

/// overlay 保持 44 dp 高，以保留标准滑块命中高度和纵向拖动区域。
/// thumb 本身则由 [_DonutThumbShape] / [_DonutRangeThumbShape] 绘制。
const Size _kSliderPlaceholder = Size(18, 44);

/// 数值变化动画时长。取 180ms：比 framework 自己的 75ms 离散吸附动画略长，
/// 肉眼能看出「滑过去」但不会显得拖沓。
const Duration _kValueAnimationDuration = Duration(milliseconds: 180);

/// overlay 透明度：Material 默认 0.12 → 31/255。
/// 现在 overlay 形状什么都不画（见 [_InvisibleOverlayShape]），此值仅为保持
/// 主题字段完整、避免其它调用点拿到 null。
const int _kOverlayAlpha = 31;

const double _kDonutThumbRadius = 8.5;
const double _kDonutThumbStrokeWidth = 3;

/// 进度条不确定态简洁进度段穿过轨道的周期。
const int _kIndeterminateDurationMs = 1800;

// ═══════════════════════════════════════════
// 表面配置指纹（玻璃样式）
// ═══════════════════════════════════════════

/// 轨道渲染所需的配置指纹：只订阅影响渲染的字段，
/// 进度 / 日志等高频 notify 不会重建滑块（与 AppCard 的 `_CardGlassKey` 同一思路）。
@immutable
class _TrackCfg {
  /// 「样式 → 不使用卡片玻璃效果」：不做高斯模糊，退回半透明底色（低配省电档）。
  final bool noGlass;

  /// 「样式 → 玻璃底色遵循主题色」：玻璃底色改用主题色而不是白/灰。
  final bool follow;

  const _TrackCfg({required this.noGlass, required this.follow});

  @override
  bool operator ==(Object other) =>
      other is _TrackCfg && other.noGlass == noGlass && other.follow == follow;

  @override
  int get hashCode => Object.hash(noGlass, follow);
}

_TrackCfg _trackCfgOf(BuildContext context) =>
    context.select<AppState, _TrackCfg>(
      (s) => _TrackCfg(
        noGlass: s.config.noCardGlass,
        follow: s.config.glassFollowTheme,
      ),
    );

// ═══════════════════════════════════════════
// 留空段的玻璃底（滑块 / 进度条 / 分段进度条共用）
// ═══════════════════════════════════════════

/// 轨道「未填充段」的玻璃底 —— 全应用唯一实现。
///
/// * 默认：高斯模糊（BackdropFilter，取样的是卡片/页面**真实**的背景）
///   + 极淡的白色底 + 细描边 → 参考图里那段「留白」；
/// * `noGlass`（设置 → 样式 → 不使用卡片玻璃效果）：跳过模糊，只用半透明底色，
///   给低配设备留一个省电档；
/// * `follow`（玻璃底色遵循主题色）：底色改用主题色淡染，与卡片/药丸一致。
///
/// 形状恒为胶囊（圆角 = 高度 / 2），与填充段同高，因此填充段压上去之后
/// 看到的是一条完整的胶囊。
class AppTrackGlass extends StatelessWidget {
  const AppTrackGlass({super.key, required this.height, this.radius});

  /// 轨道高度（= 胶囊直径）。
  final double height;

  /// 覆盖圆角（默认两端全圆角）。分段进度条等多段场景可传入自定义圆角。
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cfg = _trackCfgOf(context);
    final br = radius ?? BorderRadius.circular(height / 2);

    // 底色：默认极淡的白（浅色主题下是磨砂白、深色主题下是磨砂黑），
    // 开启「遵循主题色」时用主题色淡染。
    final Color base = cfg.follow ? scheme.primary : Colors.white;
    final Color tint = cfg.noGlass
        ? scheme.surfaceContainerHighest.withAlpha(isDark ? 200 : 220)
        : base.withAlpha(cfg.follow ? (isDark ? 34 : 46) : (isDark ? 28 : 104));

    final bool mobile = isMobilePlatform;
    final bool reduced = mobile && mobileGlassEffectsReducedOf(context);
    final double sigma = mobile
        ? mobileGlassSigma(_kTrackGlassSigma)
        : effectiveGlassSigma(_kTrackGlassSigma);
    final Color outline = MediaQuery.highContrastOf(context)
        ? scheme.onSurface
        : (cfg.noGlass
              ? scheme.outlineVariant.withAlpha(isDark ? 60 : 80)
              : Colors.white.withAlpha(isDark ? 46 : 150));
    final Widget fill = DecoratedBox(
      decoration: BoxDecoration(
        color: tint,
        borderRadius: br,
        border: Border.all(
          color: outline,
          width: MediaQuery.highContrastOf(context) ? 1.5 : 0.7,
        ),
      ),
    );

    if (cfg.noGlass || reduced || sigma <= 0) {
      // 省电档：不建 BackdropFilter，也就没有离屏纹理与额外 saveLayer。
      return SizedBox(height: height, width: double.infinity, child: fill);
    }
    return SizedBox(
      height: height,
      width: double.infinity,
      // ClipRRect 同时起到两个作用：把胶囊外的模糊裁掉 + 限定 BackdropFilter
      // 的取样范围（不裁剪的 backdrop 滤镜会按整块离屏分配）。
      child: ClipRRect(
        borderRadius: br,
        child: BackdropFilter(
          enabled: !DesktopResizeScope.isResizingOf(context),
          // 轨道 σ 恒定，走缓存 → 设置页里几十个滑块不再各自新建 filter。
          filter: cachedGlassBlur(effectiveGlassSigma(_kTrackGlassSigma)),
          child: fill,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 自绘形状：胶囊轨道 + 甜甜圈 thumb
// ═══════════════════════════════════════════

/// 「只占位、不绘制」的 overlay 形状。
///
/// 用途：既满足「滑块附近不能出现圆」（framework 默认的 RoundSliderOverlayShape 是
/// 圆形光晕），又保留 overlay 在布局上的作用 —— 它决定了 Slider 的固有高度
/// （见 [_kSliderPlaceholder]）。paint 里什么都不画。
class _InvisibleOverlayShape extends SliderComponentShape {
  const _InvisibleOverlayShape(this.size);

  final Size size;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => size;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {}
}

/// Draw a clear, theme-colored ring with a surface-colored centre.
void _paintDonutThumb(
  Canvas canvas,
  Offset center, {
  required Color color,
  required Color holeColor,
  double radius = _kDonutThumbRadius,
}) {
  final double strokeWidth = math.min(_kDonutThumbStrokeWidth, radius * 0.36);
  final double ringRadius = radius - strokeWidth * 0.75;
  canvas.drawCircle(center, radius, Paint()..color = holeColor);
  canvas.drawCircle(
    center,
    ringRadius,
    Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth,
  );
  canvas.drawCircle(
    center,
    ringRadius - strokeWidth / 2 - 0.5,
    Paint()..color = holeColor,
  );
}

Color _enabledThumbColor(
  SliderThemeData sliderTheme,
  Animation<double> enableAnimation,
) => neutralGray(
  ColorTween(
        begin: sliderTheme.disabledActiveTrackColor ?? sliderTheme.thumbColor,
        end: sliderTheme.thumbColor ?? sliderTheme.activeTrackColor,
      ).evaluate(enableAnimation) ??
      Colors.black,
);

/// Visible single-value thumb; the ring follows the active theme/accent color.
class _DonutThumbShape extends SliderComponentShape {
  const _DonutThumbShape({required this.holeColor});

  final Color holeColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size(_kDonutThumbRadius * 2, _kDonutThumbRadius * 2);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) => _paintDonutThumb(
    context.canvas,
    center,
    color: _enabledThumbColor(sliderTheme, enableAnimation),
    holeColor: holeColor,
  );
}

/// RangeSlider uses a separate shape interface, so both handles share the ring.
class _DonutRangeThumbShape extends RangeSliderThumbShape {
  const _DonutRangeThumbShape({required this.holeColor});

  final Color holeColor;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) =>
      const Size(_kDonutThumbRadius * 2, _kDonutThumbRadius * 2);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    bool isDiscrete = false,
    bool isEnabled = false,
    bool isOnTop = false,
    TextDirection textDirection = TextDirection.ltr,
    required SliderThemeData sliderTheme,
    Thumb thumb = Thumb.start,
    bool isPressed = false,
  }) => _paintDonutThumb(
    context.canvas,
    center,
    color: _enabledThumbColor(sliderTheme, enableAnimation),
    holeColor: holeColor,
  );
}

/// 胶囊轨道几何：轨道不再给 thumb 让位，左右各留 [_kTrackInsetX]，
/// 竖直方向在 Slider 盒内居中（与 [AppTrackGlass] 的摆放完全一致）。
Rect _capsuleRect({
  required RenderBox parentBox,
  required Offset offset,
  required double trackHeight,
}) {
  final double top = offset.dy + (parentBox.size.height - trackHeight) / 2;
  return Rect.fromLTRB(
    offset.dx + _kTrackInsetX,
    top,
    offset.dx + parentBox.size.width - _kTrackInsetX,
    top + trackHeight,
  );
}

/// 轨道公共绘制：未填充段（仅非玻璃模式）+ 已填充段（主题色实心胶囊）。
void _paintCapsuleTrack(
  Canvas canvas, {
  required Rect trackRect,
  required bool glass,
  required Color inactiveColor,
  required Color activeColor,
  required Color borderColor,
  required Offset? activeFrom,
  required Offset? activeTo,
}) {
  final Radius radius = Radius.circular(trackRect.height / 2);

  // ── 未填充段 ──
  // glass = true 时不画：留空段由 AppTrackGlass 提供（含真实高斯模糊），
  // 这里再画一层会把玻璃盖住。
  if (!glass) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect, radius),
      Paint()..color = inactiveColor,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(trackRect.deflate(0.35), radius),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.7
        ..color = borderColor,
    );
  }

  // ── 已填充段 ──
  // 两端都是圆角（半径 = 半高）：填充很短时 Skia 会自动收窄半径，
  // 画出来是一个小圆头而不是方块。
  final Offset? from = activeFrom;
  final Offset? to = activeTo;
  if (from == null || to == null) return;
  final double left = math.min(from.dx, to.dx);
  final double right = math.max(from.dx, to.dx);
  final double w = right - left;
  if (w <= 0.01) return;
  final fill = RRect.fromRectAndRadius(
    Rect.fromLTRB(left, trackRect.top, right, trackRect.bottom),
    radius,
  );
  canvas.drawRRect(fill, Paint()..color = activeColor);
}

/// 单值滑块轨道：胶囊形，只画已填充段。
class _CapsuleTrackShape extends SliderTrackShape with BaseSliderTrackShape {
  const _CapsuleTrackShape({required this.glass, required this.borderColor});

  /// true = 留空段交给 [AppTrackGlass]（未填充色传的是透明）。
  final bool glass;

  /// 非玻璃模式下未填充段的细描边色。
  final Color borderColor;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => _capsuleRect(
    parentBox: parentBox,
    offset: offset,
    trackHeight: sliderTheme.trackHeight ?? kAppTrackHeight,
  );

  /// 必须 false。`isRounded = true` 时 framework 会把 thumb 中心按
  /// `trackRect.height` 内缩（见 RenderSlider._calcThumbCenter 的 padding），
  /// 在厚轨道下会让填充段在 value=0 时露出一小截、value=1 时又到不了右端。
  @override
  bool get isRounded => false;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required TextDirection textDirection,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isDiscrete = false,
    bool isEnabled = false,
    double additionalActiveTrackHeight = 2,
  }) {
    if (sliderTheme.trackHeight == null || sliderTheme.trackHeight! <= 0) {
      return;
    }
    final Rect trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final Color inactive =
        ColorTween(
          begin: sliderTheme.disabledInactiveTrackColor,
          end: sliderTheme.inactiveTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;
    final Color active =
        ColorTween(
          begin: sliderTheme.disabledActiveTrackColor,
          end: sliderTheme.activeTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;

    // LTR：填充段从轨道左端长到 thumb 中心；RTL：从右端长过去。
    _paintCapsuleTrack(
      context.canvas,
      trackRect: trackRect,
      glass: glass,
      inactiveColor: inactive,
      activeColor: active,
      borderColor: borderColor,
      activeFrom: textDirection == TextDirection.ltr
          ? trackRect.centerLeft
          : trackRect.centerRight,
      activeTo: Offset(thumbCenter.dx, trackRect.center.dy),
    );
  }
}

/// 区间滑块轨道：胶囊形；两个 thumb 之间为已填充段。
///
/// 注意基类是 [RangeSliderTrackShape]（与 [SliderTrackShape] 不通用）：
/// 它的 paint 多出 endThumbCenter、且**没有** additionalActiveTrackHeight。
class _CapsuleRangeTrackShape extends RangeSliderTrackShape
    with BaseSliderTrackShape {
  const _CapsuleRangeTrackShape({
    required this.glass,
    required this.borderColor,
  });

  final bool glass;
  final Color borderColor;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => _capsuleRect(
    parentBox: parentBox,
    offset: offset,
    trackHeight: sliderTheme.trackHeight ?? kAppTrackHeight,
  );

  /// 同 [_CapsuleTrackShape.isRounded]：区间滑块有同一套内缩逻辑。
  @override
  bool get isRounded => false;

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset startThumbCenter,
    required Offset endThumbCenter,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    if (sliderTheme.trackHeight == null || sliderTheme.trackHeight! <= 0) {
      return;
    }
    final Rect trackRect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    final Color inactive =
        ColorTween(
          begin: sliderTheme.disabledInactiveTrackColor,
          end: sliderTheme.inactiveTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;
    final Color active =
        ColorTween(
          begin: sliderTheme.disabledActiveTrackColor,
          end: sliderTheme.activeTrackColor,
        ).evaluate(enableAnimation) ??
        Colors.transparent;

    _paintCapsuleTrack(
      context.canvas,
      trackRect: trackRect,
      glass: glass,
      inactiveColor: inactive,
      activeColor: active,
      borderColor: borderColor,
      activeFrom: startThumbCenter,
      activeTo: endThumbCenter,
    );
  }
}

/// 主题层统一入口：`AppTheme` 的 sliderTheme 直接使用它，保证「显式用 AppSlider 的
/// 地方」与「仍用原生 Slider 的地方」外观完全一致 ——
/// 全应用只有这一处滑块规格定义（见文件头注释）。
///
/// 注意 `glassTrack`：原生 Slider 没有地方放 [AppTrackGlass]（那需要一层 widget），
/// 所以默认 false —— 此时未填充段用一块近似毛玻璃的**半透明白**实心填充兜底，
/// 观感与玻璃几乎一致；`AppSlider` / `AppRangeSlider` 传 true，留空段改由真正的
/// 高斯模糊层负责。
SliderThemeData appSliderThemeFor(
  ColorScheme scheme, {
  bool compact = false,
  Color? accent,
  bool glassTrack = false,
}) => _appSliderTheme(
  scheme: scheme,
  accent: accent ?? scheme.primary,
  trackHeight: compact ? kAppCompactTrackHeight : kAppTrackHeight,
  glassTrack: glassTrack,
  thumbHoleColor: neutralGray(scheme.surface),
);

/// 构造整套滑块主题（单值 / 区间共用）。
///
/// 只显式给「配色 + 三个形状」，其余字段留 null：framework 会用
/// `sliderTheme.xxx ?? defaults.xxx` 填默认值，所以禁用态颜色、tickMark、
/// 数值气泡等仍然沿用 Material 默认，不会因为这里少写而变成 null。
SliderThemeData _appSliderTheme({
  required ColorScheme scheme,
  required Color accent,
  required double trackHeight,
  required bool glassTrack,
  required Color thumbHoleColor,
}) {
  final bool isDark = scheme.brightness == Brightness.dark;
  // 细描边用白色系：玻璃底与填充都是浅/主题色，一道浅色描边能把边界勾出来。
  final Color borderColor = Colors.white.withAlpha(isDark ? 46 : 150);
  return SliderThemeData(
    trackHeight: trackHeight,
    activeTrackColor: accent,
    // 玻璃模式下必须是**透明**：未填充段由 AppTrackGlass 画（含真实模糊），
    // 这里再填一块实色就把玻璃盖住了。
    inactiveTrackColor: glassTrack
        ? Colors.transparent
        : Colors.white.withAlpha(isDark ? 28 : 104),
    thumbColor: neutralGray(scheme.onSurface),
    overlayColor: accent.withAlpha(_kOverlayAlpha),
    // A compact donut thumb makes the active edge explicit without a glow.
    thumbShape: _DonutThumbShape(holeColor: thumbHoleColor),
    trackShape: _CapsuleTrackShape(glass: glassTrack, borderColor: borderColor),
    rangeThumbShape: _DonutRangeThumbShape(holeColor: thumbHoleColor),
    rangeTrackShape: _CapsuleRangeTrackShape(
      glass: glassTrack,
      borderColor: borderColor,
    ),
    // 不要按下时的圆形光晕，但也不能用 SliderComponentShape.noOverlay：
    // overlay 的尺寸参与 framework 的固有高度计算（见 _kSliderPlaceholder）。
    overlayShape: const _InvisibleOverlayShape(_kSliderPlaceholder),
    // 离散刻度的默认形状是 RoundSliderTickMarkShape（⌀4 圆点）；用户要「不要圆」，
    // 因此关闭刻度点（divisions 的吸附行为不受影响）。
    tickMarkShape: SliderTickMarkShape.noTickMark,
  );
}

// ═══════════════════════════════════════════
// AppSlider：单值滑块
// ═══════════════════════════════════════════

/// 统一的单值滑块。参数与 framework 的 [Slider] 对齐，
/// 只是外观固定为项目统一规格（见文件头注释）。
///
/// 与 [Slider] 的行为差异只有一处：**非拖动状态下** value 被外部改动时，
/// thumb 用 [_kValueAnimationDuration] 平滑滑到新值；拖动过程中则完全跟手。
///
/// 节流语义不受影响：本组件不缓存、不延迟 [onChanged] / [onChangeEnd]，
/// 调用方仍然可以「拖动只改本地 state、onChangeEnd 才写全局配置」（见
/// ai_settings_mobile.dart 的 _TemperatureSlider），也可以像步骤编辑器那样
/// 每次 onChanged 都写参数，二者都保持原样。
class AppSlider extends StatefulWidget {
  const AppSlider({
    super.key,
    required this.value,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.label,
    this.onChanged,
    this.onChangeEnd,
    this.color,
    this.compact = false,
  });

  /// 当前值（受控，由调用方持有，与 [Slider.value] 语义一致）。
  final double value;

  /// 最小值，默认 0。
  final double min;

  /// 最大值，默认 1。
  final double max;

  /// 分段数（非 null 时为离散滑块，会显示刻度并吸附）。
  final int? divisions;

  /// 数值气泡文案（显示在 thumb 上方）。
  final String? label;

  /// 值变化回调；为 null 时滑块禁用。
  final ValueChanged<double>? onChanged;

  /// 拖动结束回调（framework 的 onChangeEnd 语义，用于「松手才提交」）。
  final ValueChanged<double>? onChangeEnd;

  /// 覆盖主题色。用于「滑块本身就是颜色」的场景（字幕编辑器的色相/饱和度/亮度条）。
  final Color? color;

  /// 紧凑尺寸（轨道 11 / 填充与轨道同高），用于密集表单。
  /// 默认 false：统一规格就是 [kAppTrackHeight]，除确有必要不要打开。
  final bool compact;

  @override
  State<AppSlider> createState() => _AppSliderState();
}

class _AppSliderState extends State<AppSlider>
    with SingleTickerProviderStateMixin {
  /// 拖动中的本地值。非 null 表示用户正在拖动 —— 此时直接跟手、不做数值动画，
  /// 既避免填充边缘落后手指，也避免和上层回传的 value 互相打架
  /// （上层可能只在 onChangeEnd 才写全局配置，拖动期间 value 根本不变）。
  double? _dragValue;

  /// 实际绘制出来的值：拖动时 = 手指值，其余时候 = 数值动画的当前帧。
  late double _shown = _clamp(widget.value);

  // 在 initState 里创建（而不是用 late 字段初始化器）：late 只在首次访问时才求值，
  // 若组件在首次 build 前就被移除，dispose() 反而会创建一个已失效的 Ticker。
  late final AnimationController _valueController;

  Animation<double>? _valueTween;

  double _clamp(double v) =>
      v < widget.min ? widget.min : (v > widget.max ? widget.max : v);

  @override
  void initState() {
    super.initState();
    _valueController = AnimationController(
      vsync: this,
      duration: _kValueAnimationDuration,
    );
    _valueController.addListener(_handleValueTick);
  }

  void _handleValueTick() {
    final Animation<double>? tween = _valueTween;
    if (!mounted || tween == null) return;
    setState(() => _shown = _clamp(tween.value));
  }

  @override
  void didUpdateWidget(covariant AppSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 只有「非拖动状态下 value 被外部改动」才做平滑动画：重置按钮、预设 chip、
    // 从配置里载入数值等场景，填充边缘滑过去而不是瞬移。
    if (widget.value != oldWidget.value && _dragValue == null) {
      _animateTo(widget.value);
    }
  }

  void _animateTo(double target) {
    final double to = _clamp(target);
    if (MediaQuery.disableAnimationsOf(context)) {
      _valueController.stop();
      _valueTween = null;
      _shown = to;
      return;
    }
    if ((to - _shown).abs() < 1e-9) {
      // 直接赋值即可：本方法只从 didUpdateWidget 调用，之后紧接着就是本组件的重建，
      // 不需要（也不应该在 build 期间）再 setState。
      _shown = to;
      return;
    }
    _valueTween = Tween<double>(begin: _shown, end: to).animate(
      CurvedAnimation(parent: _valueController, curve: Curves.easeOutCubic),
    );
    _valueController.forward(from: 0);
  }

  @override
  void dispose() {
    _valueController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color accent = widget.color ?? scheme.primary;
    final double trackHeight = widget.compact
        ? kAppCompactTrackHeight
        : kAppTrackHeight;
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion && _valueController.isAnimating) {
      _valueController.stop();
      _valueTween = null;
      _shown = _clamp(widget.value);
    }

    return SliderTheme(
      data: _appSliderTheme(
        scheme: scheme,
        accent: accent,
        trackHeight: trackHeight,
        glassTrack: true,
        thumbHoleColor: neutralGray(scheme.surface),
      ),
      child: Stack(
        children: [
          // 轨道留空段的玻璃（在最底层：Slider 只画填充段，压在上面）。
          Positioned.fill(
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.center,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _kTrackInsetX,
                  ),
                  child: AppTrackGlass(height: trackHeight),
                ),
              ),
            ),
          ),
          Slider(
            value: _clamp(_dragValue ?? _shown),
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            label: widget.label,
            onChangeStart: (_) {
              _valueController.stop();
            },
            onChanged: widget.onChanged == null
                ? null
                : (double value) {
                    setState(() {
                      _dragValue = value;
                      _shown = _clamp(value);
                    });
                    // 拖动期间停掉数值动画，保证完全跟手。
                    _valueController.stop();
                    widget.onChanged!(value);
                  },
            onChangeEnd: (double value) {
              setState(() {
                _dragValue = null;
                _shown = _clamp(value);
              });
              widget.onChangeEnd?.call(value);
            },
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════
// AppRangeSlider：双滑块
// ═══════════════════════════════════════════

/// 统一的双滑块（区间）组件，外观与 [AppSlider] 一致：两个 thumb 之间是主题色
/// 实心胶囊，两端未选中的部分是玻璃。
///
/// 除外观外完全等同于 framework 的 [RangeSlider]（含 minThumbSeparation、
/// divisions 吸附、labels 气泡），因此调用方只需把 `RangeSlider(` 换成
/// `AppRangeSlider(` 并补上 import。
class AppRangeSlider extends StatefulWidget {
  const AppRangeSlider({
    super.key,
    required this.values,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.labels,
    this.onChanged,
    this.onChangeEnd,
    this.color,
    this.compact = false,
  });

  /// 当前区间。
  final RangeValues values;

  final double min;
  final double max;

  /// 分段数（非 null 时为离散，会吸附并显示刻度）。
  final int? divisions;

  /// 两个 thumb 的气泡文案。
  final RangeLabels? labels;

  /// 区间变化回调；为 null 时禁用。
  final ValueChanged<RangeValues>? onChanged;

  /// 拖动结束回调。
  final ValueChanged<RangeValues>? onChangeEnd;

  /// 覆盖主题色。
  final Color? color;

  /// 紧凑尺寸（与 [AppSlider.compact] 同义）。
  final bool compact;

  @override
  State<AppRangeSlider> createState() => _AppRangeSliderState();
}

class _AppRangeSliderState extends State<AppRangeSlider> {
  bool _dragging = false;

  /// 保留本地区间，保证上层仅在 onChangeEnd 写回时也能跟手。
  RangeValues? _dragValues;

  @override
  void didUpdateWidget(covariant AppRangeSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    final RangeValues? local = _dragValues;
    if (local == null || _dragging) return;
    // 上层已追上 -> 交回受控值；外部显式改动（预设/重置）-> 同样以外部为准。
    // 注意不能在 onChangeEnd 里立刻清：上层可能异步写回，清了 thumb 会回弹。
    if (widget.values == local || widget.values != oldWidget.values) {
      _dragValues = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color accent = widget.color ?? scheme.primary;
    final double trackHeight = widget.compact
        ? kAppCompactTrackHeight
        : kAppTrackHeight;
    final RangeValues shown = _dragValues ?? widget.values;

    return SliderTheme(
      data: _appSliderTheme(
        scheme: scheme,
        accent: accent,
        trackHeight: trackHeight,
        glassTrack: true,
        thumbHoleColor: neutralGray(scheme.surface),
      ),
      child: Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: Align(
                alignment: Alignment.center,
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: _kTrackInsetX,
                  ),
                  child: AppTrackGlass(height: trackHeight),
                ),
              ),
            ),
          ),
          RangeSlider(
            values: shown,
            min: widget.min,
            max: widget.max,
            divisions: widget.divisions,
            labels: widget.labels,
            onChangeStart: (_) {
              _dragging = true;
            },
            onChanged: widget.onChanged == null
                ? null
                : (RangeValues values) {
                    setState(() => _dragValues = values);
                    widget.onChanged!(values);
                  },
            onChangeEnd: (RangeValues values) {
              setState(() {
                _dragging = false;
                // 保留最后值，等上层写回后再由 didUpdateWidget 交还控制权。
                _dragValues = values;
              });
              widget.onChangeEnd?.call(values);
            },
          ),
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════
// 进度条
// ═══════════════════════════════════════════

/// Solid polygon feedback for indeterminate work.
/// Keeps the existing API and parent size constraints for all waiting states.
class AppCircularProgressIndicator extends StatelessWidget {
  const AppCircularProgressIndicator({
    super.key,
    this.strokeWidth = 4.0,
    this.color,
    this.semanticsLabel,
  });

  /// Retained for source compatibility; the solid loader has no stroke.
  final double strokeWidth;
  final Color? color;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) => PolygonMorphLoader(
    size: 36,
    color: color,
    semanticsLabel: semanticsLabel,
  );
}

/// 统一进度条，与滑块共用胶囊轨道和甜甜圈尾部。
class AppProgressBar extends StatelessWidget {
  const AppProgressBar({
    super.key,
    this.value,
    this.color,
    this.backgroundColor,
    this.height = kAppTrackHeight,
    this.animationDuration = const Duration(milliseconds: 220),
    this.semanticsLabel,
  });

  /// 进度 0..1；null 表示不确定进度。
  final double? value;

  /// 进度色，默认主题色。
  final Color? color;

  /// 轨道色。null = 走统一玻璃底；显式传入时用该实色（例如需要与底色形成对比）。
  final Color? backgroundColor;

  /// 轨道高度，默认 [kAppTrackHeight]（与滑块一致，不要轻易改）。
  final double height;

  /// 确定进度的过渡时长。
  final Duration animationDuration;

  /// 无障碍标签（例如「下载进度」）。
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Color barColor = color ?? scheme.primary;
    final Color thumbColor = neutralGray(scheme.onSurface);
    final double? v = value;
    final Color? trackColor = backgroundColor;
    final Color thumbHoleColor = neutralGray(scheme.surface);
    final bool reduceMotion = MediaQuery.disableAnimationsOf(context);
    final TextDirection textDirection = Directionality.of(context);

    // 显式指定了轨道色 → 用实色（旧行为，兼容调用方）；否则用统一玻璃底。
    final Widget track = trackColor != null
        ? SizedBox(
            height: height,
            width: double.infinity,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(height / 2),
              ),
            ),
          )
        : AppTrackGlass(height: height);

    return Semantics(
      label: semanticsLabel,
      value: v == null ? null : '${(v.clamp(0.0, 1.0) * 100).round()}%',
      role: v == null && reduceMotion
          ? ui.SemanticsRole.loadingSpinner
          : ui.SemanticsRole.none,
      excludeSemantics: v == null && reduceMotion,
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            track,
            if (v == null)
              _IndeterminateBar(
                color: barColor,
                animate: !reduceMotion,
                textDirection: textDirection,
              )
            else if (reduceMotion)
              CustomPaint(
                painter: _AppProgressBarPainter(
                  valueColor: barColor,
                  value: v.clamp(0.0, 1.0),
                  textDirection: textDirection,
                  thumbColor: thumbColor,
                  thumbHoleColor: thumbHoleColor,
                ),
              )
            else
              TweenAnimationBuilder<double>(
                tween: Tween<double>(end: v.clamp(0.0, 1.0)),
                duration: reduceMotion ? Duration.zero : animationDuration,
                curve: Curves.easeOutCubic,
                builder:
                    (BuildContext context, double animated, Widget? child) =>
                        CustomPaint(
                          painter: _AppProgressBarPainter(
                            valueColor: barColor,
                            value: animated,
                            textDirection: textDirection,
                            thumbColor: thumbColor,
                            thumbHoleColor: thumbHoleColor,
                          ),
                        ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Paints the determinate fill and its matching donut-shaped progress tail.
class _AppProgressBarPainter extends CustomPainter {
  const _AppProgressBarPainter({
    required this.valueColor,
    required this.value,
    required this.textDirection,
    required this.thumbColor,
    required this.thumbHoleColor,
  });

  final Color valueColor;
  final double value;
  final TextDirection textDirection;
  final Color thumbColor;
  final Color thumbHoleColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final double fillWidth = size.width * value.clamp(0.0, 1.0);
    if (fillWidth <= 0.01) return;

    final bool isLtr = textDirection == TextDirection.ltr;
    final double fillLeft = isLtr ? 0 : size.width - fillWidth;
    final double fillRight = isLtr ? fillWidth : size.width;
    final RRect fill = RRect.fromRectAndRadius(
      Rect.fromLTRB(fillLeft, 0, fillRight, size.height),
      Radius.circular(size.height / 2),
    );
    canvas.drawRRect(fill, Paint()..color = valueColor);

    final double radius = math.min(
      _kDonutThumbRadius,
      math.min(size.height / 2, size.width / 2),
    );
    final double endpoint = isLtr ? fillRight : fillLeft;
    final double thumbX = endpoint.clamp(radius, size.width - radius);
    _paintDonutThumb(
      canvas,
      Offset(thumbX, size.height / 2),
      color: thumbColor,
      holeColor: thumbHoleColor,
      radius: radius,
    );
  }

  @override
  bool shouldRepaint(_AppProgressBarPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.valueColor != valueColor ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.thumbColor != thumbColor ||
      oldDelegate.thumbHoleColor != thumbHoleColor;
}

/// Static or animated indeterminate progress; static mode creates no ticker.
/// The track itself is supplied by [AppTrackGlass].
class _IndeterminateBar extends StatefulWidget {
  const _IndeterminateBar({
    required this.color,
    required this.animate,
    required this.textDirection,
  });

  final Color color;
  final bool animate;
  final TextDirection textDirection;

  @override
  State<_IndeterminateBar> createState() => _IndeterminateBarState();
}

class _IndeterminateBarState extends State<_IndeterminateBar>
    with SingleTickerProviderStateMixin {
  AnimationController? _controller;

  @override
  void initState() {
    super.initState();
    _updateAnimation();
  }

  @override
  void didUpdateWidget(covariant _IndeterminateBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animate != widget.animate) _updateAnimation();
  }

  void _updateAnimation() {
    if (widget.animate) {
      _controller ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: _kIndeterminateDurationMs),
      );
      _controller!.repeat();
    } else {
      // Keep the controller for later accessibility preference changes.
      _controller?.stop();
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.infinite,
    painter: _IndeterminateBarPainter(
      valueColor: widget.color,
      animation: widget.animate ? _controller : null,
      textDirection: widget.textDirection,
      staticPhase: 0.5,
    ),
  );
}

/// A simple rounded loading segment, reversed for RTL layouts.
class _IndeterminateBarPainter extends CustomPainter {
  _IndeterminateBarPainter({
    required this.valueColor,
    required this.animation,
    required this.textDirection,
    required this.staticPhase,
  }) : super(repaint: animation);

  final Color valueColor;
  final Animation<double>? animation;
  final TextDirection textDirection;
  final double staticPhase;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final double segmentWidth = math.min(
      size.width,
      math.max(size.height * 2.2, size.width * 0.26),
    );
    if (segmentWidth <= 0) return;
    final double phase = (animation?.value ?? staticPhase).clamp(0.0, 1.0);
    final bool isLtr = textDirection == TextDirection.ltr;
    final double travel = size.width + segmentWidth;
    final double left = isLtr
        ? -segmentWidth + travel * phase
        : size.width - travel * phase;
    final RRect segment = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, 0, segmentWidth, size.height),
      Radius.circular(math.min(segmentWidth, size.height) / 2),
    );
    final RRect track = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(size.height / 2),
    );
    canvas.save();
    canvas.clipRRect(track);
    canvas.drawRRect(segment, Paint()..color = valueColor);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_IndeterminateBarPainter oldDelegate) =>
      oldDelegate.valueColor != valueColor ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.staticPhase != staticPhase ||
      oldDelegate.animation != animation;
}
