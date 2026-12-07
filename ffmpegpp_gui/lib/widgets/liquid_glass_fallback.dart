import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as lgw;
import 'package:material_ui/material_ui.dart';
import 'package:oc_liquid_glass/oc_liquid_glass.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../theme/app_neutral_surface.dart';
import 'desktop_resize_scope.dart';

/// 液态玻璃能力判定与 Skia 回退渲染。
///
/// 背景：oc_liquid_glass 的「真液态玻璃」（折射/镜面高光/光斑）依赖
/// `ImageFilter.shader` 作为 backdrop 滤镜，而 dart:ui 明确
/// `ImageFilter.isShaderFilterSupported == _impellerEnabled` —— 只有
/// Impeller 渲染引擎支持。flutter tools 对桌面端（platformDefault）总是传
/// `enable-impeller=false`（flutter_tools/src/desktop_device.dart），因此
/// **Windows 默认 Skia 下 shader 玻璃整体跳过（_RenderLiquidGlassGroup.paint
/// 直接退回 super.paint），玻璃完全不可见**。
///
/// [gpuGlassEnabledOf] 仅门控 oc_liquid_glass 的高级 backdrop 折射路径。
/// 移动端且引擎支持时使用该路径；桌面端改由 [LiquidGlassBackdrop] 提供
/// liquid_glass_widgets 标准 Paint.shader 表面（预热成功且圆角兼容时），
/// 否则保留高斯模糊与倒角高光；标准路径不捕获背景、不提供任意底层内容折射。

bool get _isDesktopGlassPlatform =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

Future<bool>? _desktopGlassInitialization;
bool _desktopGlassReady = false;
Future<bool> Function()? _desktopGlassTestLoader;

/// Preload only the standard shader, once per engine, before any window runs.
/// No widget starts async initialization; failures retain the legacy backdrop.
Future<bool> initializeDesktopGlass() =>
    _desktopGlassInitialization ??= _initializeDesktopGlass();

Future<bool> _initializeDesktopGlass() async {
  if (!_isDesktopGlassPlatform) return false;
  try {
    final loader = _desktopGlassTestLoader;
    if (loader != null) return _desktopGlassReady = await loader();
    // preWarm swallows asset errors. Probe the exact asset first: Flutter's
    // FragmentProgram registry caches it, so preWarm reuses the same program.
    final program = await FragmentProgram.fromAsset(
      'packages/liquid_glass_widgets/shaders/lightweight_glass.frag',
    );
    final probe = program.fragmentShader();
    probe.dispose();
    await lgw.LightweightLiquidGlass.preWarm();
    // No public package ready getter exists. The probe verifies the load path;
    // the package also retains its own tinted fallback if shader creation fails.
    return _desktopGlassReady = true;
  } catch (error) {
    debugPrint('Desktop standard glass unavailable: $error');
    return _desktopGlassReady = false;
  }
}

@visibleForTesting
void resetDesktopGlassForTesting({Future<bool> Function()? loader}) {
  _desktopGlassInitialization = null;
  _desktopGlassReady = false;
  _desktopGlassTestLoader = loader;
}

/// 当前平台是否支持 shader 级液态玻璃 backdrop。
bool get shaderGlassSupported => ImageFilter.isShaderFilterSupported;

/// 液态玻璃 shader 的统一参数（全应用唯一一份 const 实例）。
///
/// 必须保持 const：所有玻璃共用同一实例，避免每次 build 新建 settings
/// 触发 shader uniform 重置（表现为液态玻璃「来回跳跃」）。
/// （历史上这里还有「折射强度 / 镜面高光」两个可调项，用户实测无感且多余，已移除；
///  模糊强度同理：真正影响到的是回退/模糊分支的 σ，由各调用点常量 + [effectiveGlassSigma] 决定。）
const OCLiquidGlassSettings kLiquidGlassSettings = OCLiquidGlassSettings(
  // refractStrength（负 = 凹透镜）给水滴折射；spec 给柔和的角部镜面光泽；
  // blurRadiusPx/lightbandStrength 关闭（光带在较高内容上是横向分界线）。
  //
  // 2026-11-15：spec 从 0.62/48/10 收到 0.40/64/6。原来的角部高光在小面积
  // 控件（药丸 / 下拉）上会糊成四块「斜面」，用户反馈「莫名其妙有倒角高光」；
  // 收窄宽度 + 提高聚焦度后只剩一点湿润的光泽。
  refractStrength: -0.10,
  blurRadiusPx: 0.0,
  specStrength: 0.40,
  specPower: 64,
  specWidth: 6,
  lightbandStrength: 0.0,
  lightbandColor: Colors.white,
);

/// 本平台下是否走 GPU 液态玻璃 shader 路径。
///
/// 判定 = `shaderGlassSupported && isMobilePlatform`：**只有移动端走 shader**。
///
/// ⚠️ 桌面端（Windows / macOS / Linux）**一律**走 [LiquidGlassBackdrop] 回退，
/// 即使用户在设置里打开了「PC 端 GPU 液态玻璃」也不生效。该开关因此不再被本
/// 函数读取 —— 也刻意**不**再订阅它：订阅只会让拨动开关重建全部玻璃，而它已
/// 不影响任何渲染分支（`shaderGlassSupported` 与 `isMobilePlatform` 都是常量）。
///
/// 以下为原 oc backdrop 路径的历史问题记录（不是本次适配的实机测量）：
/// * `ImageFilter.shader` 要求 shader 的第一个 vec2 uniform 由引擎写入「绑定纹理
///   尺寸」，第一个 sampler2D 为滤镜输入，而 `FlutterFragCoord()` 处于该纹理的
///   像素空间（Impeller：`Size size = input_snapshot->texture->GetSize();
///   memcpy(uniforms_->data(), ...)`）。而 oc_liquid_glass 写入的形状 / 边界
///   uniform 用的是**场景物理像素**，二者只有在「绑定纹理 = 整帧 **且** 当前 pass
///   的 snapshot 变换为恒等」时才一致。
/// * 桌面端的窗口缩放 / 子 pass 变换让该条件不成立 → 采样到的不是壁纸。实测
///   （用户开启该开关后的截图）：**顶栏 / 左侧菜单栏 / 页签栏的玻璃里出现被放大
///   错位的壁纸片段** —— 顶栏显示的是壁纸底部的橙色地平线，而它背后实际是深色
///   夜空；侧栏显示的是大幅放大的树影。与历史反馈「PC 玻璃背景倒置且不是壁纸」
///   完全一致。
/// * 该路径同时是内存最贵的：每个玻璃面都要为 backdrop 压一层滤镜图层，桌面端
///   实测开关前后进程内存相差约 200MB（480MB ↔ 280MB）。
///
/// 结论：桌面端要恢复 shader 玻璃，必须先把坐标系 / y 取向问题在桌面后端上修掉
/// （需要能实机验证 Skia/ANGLE/Vulkan 各组合），在那之前不提供可用入口。
bool gpuGlassEnabledOf(BuildContext context) =>
    isMobilePlatform &&
    shaderGlassSupported &&
    !mobileGlassEffectsReducedOf(context);

/// Only visibility/contrast preferences change the glass material. Motion
/// preferences are handled by the interaction and transition controllers.
bool mobileGlassEffectsReducedOf(BuildContext context) =>
    MediaQuery.highContrastOf(context);

/// Keep the mobile Gaussian sampling footprint small even at maximum tuning.
double mobileGlassSigma(double value, {double max = 8.0}) {
  if (!value.isFinite || value <= 0) return 0;
  return value.clamp(0.0, max);
}

/// Mobile card windows and their shared wallpaper cache must use the same sigma.
const double kMobileCardGlassMaxSigma = 10.0;

/// 悬浮药丸 / 底栏的磨砂上限：需要 σ≈12 才有柔和雾面（卡片等仍用默认 8）。
const double kMobileFloatingGlassMaxSigma = 14.0;

/// 按用户配置参数化的液态玻璃 settings（带实例缓存）。
///
/// 为什么不直接 `OCLiquidGlassSettings(...)`：每次 build 新建实例会重新下发
/// shader uniform，移动端表现为液态玻璃「来回跳跃」闪烁（历史踩坑）。
/// 这里按参数哈希缓存同一个实例 —— 参数没变就复用同一对象；只有用户真的拖动
/// 「玻璃细节」滑块时才产生新实例（此时本来就该重绘一次）。
final Map<(double, double, double, bool, bool), OCLiquidGlassSettings>
_glassSettingsCache = {};

OCLiquidGlassSettings liquidGlassSettingsFor(
  GlassTuning t, {
  bool soft = false,
}) {
  final mobile = isMobilePlatform;
  final key = (t.highlight, t.lightPos, t.blur, soft, mobile);
  final cached = _glassSettingsCache[key];
  if (cached != null) return cached;
  if (_glassSettingsCache.length >= 64) _glassSettingsCache.clear();
  // 高光强度 → specStrength（基准 0.5）；高光位置 → specAngle（基准 4°）；
  // 模糊度 → blurRadiusPx，只取「超过基准」的部分（见 kGlassBlurBaseline）。
  // 边缘光在 shader 路径由上层容器的描边承担：shader 自带的 lightband 会画成
  // 一条横贯的亮带，在高卡片上像一条「分界线」，实测观感很差，故不启用。
  return _glassSettingsCache[key] = OCLiquidGlassSettings(
    // 清透液态玻璃：折射集中在曲面边带、中心平坦；只留极轻模糊让背景细节可见。
    refractStrength: mobile ? -0.13 : kLiquidGlassSettings.refractStrength,
    // 折射只发生在 8–24px 的曲面边带（默认 45px 会把弯折拖进中心），
    // 高指数让中心保持平坦。
    distortFalloffPx: mobile ? 18 : kLiquidGlassSettings.distortFalloffPx,
    distortExponent: mobile ? 5 : kLiquidGlassSettings.distortExponent,
    blurRadiusPx: mobile
        ? (t.blur * 0.18).clamp(0.0, 3.0)
        : soft
        ? (t.blur * 0.30).clamp(0.0, 9.0)
        : t.shaderExtraBlur,
    specStrength: mobile
        ? (0.32 * t.highlight).clamp(0.0, 0.45)
        : (kLiquidGlassSettings.specStrength * t.highlight).clamp(0.0, 2.0),
    specPower: kLiquidGlassSettings.specPower,
    specWidth: mobile ? 2 : kLiquidGlassSettings.specWidth,
    specAngle: 4 + t.lightPos * 180,
    lightbandStrength: 0.0,
    lightbandColor: Colors.white,
  );
}

/// 玻璃高斯模糊 σ：桌面端统一限制离屏纹理尺寸，优先保证低配设备帧率与显存占用。
///
/// σ16/18 的高斯模糊要在面板尺寸之外再多分配约 3σ 的离屏纹理；限制到 8 能
/// 减少每个 BackdropFilter 的采样与纹理面积，同时仍保留桌面液态玻璃的层次感。
double effectiveGlassSigma(double value) {
  if (!value.isFinite || value <= 0) return 0;
  return value.clamp(0.0, isMobilePlatform ? 24.0 : 8.0);
}

/// `ImageFilter.blur` 的进程级实例缓存（所有玻璃表面统一走这里）。
///
/// 为什么必须缓存（2026-11-15 玻璃内存审查）：
/// `ui.ImageFilter.blur(...)` 每次调用都会新建一个持有 **native handle** 的
/// Dart 对象，并向 GC 注册 finalizer。而本项目里所有玻璃件（卡片 / 面板 /
/// 药丸 / 滑块轨道 / 底栏 / CSD 标题栏）都是在 `build` 里现场构造 filter：
/// 列表滚动时「每帧 × 每张可见玻璃卡」各新建一个，`BackdropFilter` 拿到后
/// 又原样传给引擎。这些对象本身很小，但 **native 侧的资源要等 GC 跑完才回收**，
/// 高频滚动时表现为「打开玻璃后内存持续上涨、停下来也不立刻回落」。
///
/// σ 的取值集合是有限的（各表面基准 σ 固定、只随「模糊度」滑块等比缩放，
/// 桌面端还统一钳到 ≤8），所以按 σ 缓存后这些分配可以降到零，且
/// `BackdropFilter` 内部用 `==` 比较 filter —— 命中同一实例还能顺带省掉
/// 一次无谓的 `markNeedsPaint`。
///
/// 容量上限：[kGlassBlurCacheMax]。拖「模糊度」滑块时 σ 是连续值，会产生
/// 大量互不相同的键；超过上限直接整体清空重建（代价只是随后几帧重新分配，
/// 可忽略），避免缓存无限增长。缓存永不 dispose —— 最多几十个实例，
/// 常驻开销可忽略，而 dispose 反而可能让仍在帧内使用的对象失效。
const int kGlassBlurCacheMax = 64;
final Map<double, ImageFilter> _glassBlurCache = <double, ImageFilter>{};

/// 取一个 σ 对应的、可复用的 [ImageFilter.blur]（见 [kGlassBlurCacheMax]）。
///
/// 语义与 `ImageFilter.blur(sigmaX: s, sigmaY: s)` 完全一致，σ ≤ 0 时返回
/// 同一个「零模糊」实例（与现状一致：`BackdropFilter` 收到 σ=0 等价于不模糊）。
ImageFilter cachedGlassBlur(double sigma) {
  if (!sigma.isFinite || sigma <= 0) return _kGlassZeroBlur;
  final cached = _glassBlurCache[sigma];
  if (cached != null) return cached;
  if (_glassBlurCache.length >= kGlassBlurCacheMax) {
    _glassBlurCache.clear();
  }
  return _glassBlurCache[sigma] = ImageFilter.blur(
    sigmaX: sigma,
    sigmaY: sigma,
  );
}

final ImageFilter _kGlassZeroBlur = ImageFilter.blur(sigmaX: 0, sigmaY: 0);

/// 液态玻璃（GPU shader）路径的基准模糊度。
///
/// 用户可调的 `glassBlur` 是**绝对 σ**（模糊样式 / 走 Skia 回退的玻璃都用它）。
/// 而 GPU shader 内部本来就不做高斯模糊（`blurRadiusPx` 一直是 0，观感是
/// 「清晰 + 折射」），若把 σ 直接灌进去会平白改变既有观感。因此 shader 路径只
/// 额外模糊「超过本基准」的部分：`glassBlur == 16`（默认）→ 0，与改动前一致；
/// 往上调才会变糊，往下调不会变清晰（下限就是 0）。
const double kGlassBlurBaseline = 16.0;

/// 「调用点基准 σ → 生效 σ」的统一换算。
///
/// 为什么是**等比**而不是直接取 `tuning.blur`：各玻璃表面的历史基准 σ 本来就
/// 不同（卡片 16、GlassPanel 默认 12、编辑器面板 6、CSD 窗口
/// 标题栏 18），直接取绝对值会把默认观感统一改成 16。等比换算保证
/// **默认参数（glassBlur = 16）= 各表面 σ 与改动前逐像素一致**，只有用户真的
/// 拖动「模糊度」滑块时全部同步增减；Windows 上再由 [effectiveGlassSigma]
/// 钳到 ≤8（离屏纹理内存，见其注释）。
///
/// 凡是不想被「模糊度」滑块牵动的固定玻璃，请显式写常量并注明理由。
double tunedGlassSigma(double base, GlassTuning tuning) =>
    effectiveGlassSigma(base * (tuning.blur / kGlassBlurBaseline));

/// 「调用点基准 tint alpha → 生效 alpha」：乘以 [GlassTuning.tintScale]（通透度）。
///
/// 与 [tunedGlassSigma] 同理：默认通透度（0.45）→ 系数 1.0，各表面默认 alpha
/// 不变；拖动「通透度」滑块时全部同步增减。
int tunedGlassAlpha(int baseAlpha, GlassTuning tuning) =>
    (baseAlpha * tuning.tintScale).round().clamp(0, 255);

/// 通透度的基准值（= [AppConfig.glassClarity] 的默认值）。
/// 见 [GlassTuning.tintScale]：默认值即系数 1.0（各处默认 alpha 不变）。
const double kGlassClarityBaseline = 0.45;

/// 边缘光缩放：把「基准描边」按 edge 参数放大 / 缩小。
/// edge = 1（默认）时返回原值，保证默认观感不变。
({double alpha, double width}) edgeBorder(
  double baseAlpha,
  double baseWidth,
  double edge,
) {
  final e = edge.clamp(0.0, 2.0);
  return (
    alpha: (baseAlpha * e).clamp(0.0, 1.0),
    width: (baseWidth * e).clamp(0.0, 3.0),
  );
}

/// 「设置 → 样式 → 玻璃细节」的参数包（也是 `context.select` 的配置指纹）。
///
/// 为什么打包成一个值对象：玻璃的所有渲染路径（AppCard / MobileGlassPill /
/// MobileNavRail / LiquidGlassBackdrop / GlassPanel）都要读同一份参数，
/// 逐字段 select 会让每处都写 5 个 select；打包后只订阅一次，且只有真的
/// 影响渲染的字段变化才重建（进度/日志等高频 notify 不会重建玻璃）。
@immutable
class GlassTuning {
  /// 模糊度（σ，0~30）
  final double blur;

  /// 通透度（0~1）：越大越通透（底色越淡）
  final double clarity;

  /// 高光强度（0~1.6，1 = 基准）
  final double highlight;

  /// 高光位置（0~1）：0 = 左上受光（基准），1 = 右下受光
  final double lightPos;

  /// 边缘光强度（0~2，1 = 基准）
  final double edge;

  const GlassTuning({
    this.blur = 16.0,
    this.clarity = 0.45,
    this.highlight = 1.0,
    this.lightPos = 0.0,
    this.edge = 1.0,
  });

  /// tint alpha 系数：`tintAlpha = 255 × tintFactor × cardOpacity`。
  double get tintFactor => (1.0 - clarity).clamp(0.0, 1.0);

  /// 相对于「基准通透度」的 tint 缩放系数。
  ///
  /// 各调用点的基准 alpha 表达式写法不同（卡片 `130×op`、药丸与底栏
  /// `255×op`），直接统一成 `255×(1-clarity)×op` 会让默认观感发生变化。
  /// 这里改为**等比缩放**：默认 clarity（0.45）→ 系数 1.0，各处的默认 alpha
  /// 与改动前逐像素一致；拖动通透度滑块时全部同步增减。
  double get tintScale =>
      (tintFactor / (1.0 - kGlassClarityBaseline)).clamp(0.0, 4.0);

  /// 走 GPU shader 时的额外模糊 σ（见 [kGlassBlurBaseline]）。
  double get shaderExtraBlur => (blur - kGlassBlurBaseline).clamp(0.0, 30.0);

  @override
  bool operator ==(Object other) =>
      other is GlassTuning &&
      other.blur == blur &&
      other.clarity == clarity &&
      other.highlight == highlight &&
      other.lightPos == lightPos &&
      other.edge == edge;

  @override
  int get hashCode => Object.hash(blur, clarity, highlight, lightPos, edge);
}

/// 订阅玻璃细节参数。
GlassTuning glassTuningOf(BuildContext context) =>
    context.select<AppState?, GlassTuning>((s) {
      if (s == null) return const GlassTuning();
      final c = s.config;
      return GlassTuning(
        blur: c.glassBlur,
        clarity: c.glassClarity,
        highlight: c.glassHighlight,
        lightPos: c.glassLightPos,
        edge: c.glassEdge,
      );
    });

/// 真正的中性灰：把颜色中的彩度抹掉。
///
/// 为什么需要：「灰色」表面样式用的是 `ColorScheme.surfaceContainerHigh`，
/// 而 `ColorScheme.fromSeed` 生成的 neutral 色**带有种子色的色相偏移**
/// （Material You 的 tonalSpot 方案），于是选了「灰色」卡片仍会泛出主题色的
/// 色偏 —— 用户反馈「样式选成灰色后是灰色夹杂主题色」。这里统一去饱和。
Color neutralGray(Color c) => HSLColor.fromColor(c).withSaturation(0).toColor();

/// 「跟随主题色 / 玻璃底色遵循主题色」使用的**协调主题色**。
///
/// `scheme.primary` 在暗色主题下是 tone 80 的高亮色，大面积铺成卡片底色非常
/// 刺眼（用户反馈「选择主题色又很亮」）。按 [tone] 与表面色混合后得到一个
/// 低饱和、与界面协调的底色；[tone] 由设置页的「主题色协调度」滑块控制
/// （0 = 保留原主题色，0.8 = 几乎并入表面色）。
Color harmonizedAccent(ColorScheme scheme, double tone) {
  final t = tone.clamp(0.0, 0.9);
  if (t <= 0.001) return scheme.primary;
  return Color.lerp(scheme.primary, scheme.surface, t)!;
}

/// Resolve a readable glass tint from the active theme, including Monet.
/// Neutral glass retains a subtle accent; followTheme strengthens the tint.
Color themedGlassBase(
  ColorScheme scheme,
  double tone,
  bool followTheme, {
  int second = -1,
}) {
  if (followTheme) {
    final accent = harmonizedAccent(scheme, tone);
    final blended = second >= 0
        ? Color.lerp(
            accent,
            harmonizedAccentGradient(scheme, [Color(second)], tone).first,
            0.35,
          )!
        : accent;
    return Color.lerp(scheme.surface, blended, 0.42)!;
  }
  // 非跟随（默认）：玻璃底必须是**中性**的，不再混 12% primary。
  //
  // 旧实现在 `followTheme == false` 时也混了 12% 主题色 —— Android 开启动态
  // 取色（Monet）时，壁纸色相会一路渗进卡片 / 药丸 / 菜单的玻璃底，用户看到的
  // 就是「选了液态玻璃，满屏还是莫奈色」。玻璃的质感该来自折射与边缘光，
  // 不是来自颜色。
  //
  // 提亮 8/255 而不是直接返回 surface：纯 surface 与页面底色完全同色，玻璃会
  // 彻底"消失"，分层只剩描边可读。
  return Color.alphaBlend(
    Colors.white.withValues(alpha: 8 / 255),
    neutralGray(scheme.surface),
  );
}

/// 协调主题色的渐变版（主题渐变 themeColor2 生效时用）。
List<Color> harmonizedAccentGradient(
  ColorScheme scheme,
  List<Color> grad,
  double tone,
) => [
  for (final c in grad) Color.lerp(c, scheme.surface, tone.clamp(0.0, 0.9))!,
];

/// 「设置 → 样式 → 添加边框」的配置指纹（供 `context.select` 细粒度订阅）。
///
/// 用值对象而不是分别 select 三个字段：Selector 只会在「开启状态/颜色/宽度」
/// 任一变化时重建调用方，进度/日志等高频 notify 不会重建玻璃面板。
@immutable
class BorderStyleCfg {
  final bool enabled;
  final int color;
  final double width;
  const BorderStyleCfg({
    required this.enabled,
    required this.color,
    required this.width,
  });

  @override
  bool operator ==(Object other) =>
      other is BorderStyleCfg &&
      other.enabled == enabled &&
      other.color == color &&
      other.width == width;

  @override
  int get hashCode => Object.hash(enabled, color, width);
}

/// 订阅「添加边框」配置。
BorderStyleCfg borderStyleOf(BuildContext context) =>
    context.select<AppState, BorderStyleCfg>((s) {
      final c = s.config;
      return BorderStyleCfg(
        enabled: c.borderEnabled,
        color: c.borderColor,
        width: c.borderWidth,
      );
    });

/// 给任意卡片/药丸叠加一条「用户可配置的边框」（设置 → 样式 → 添加边框）。
///
/// 为什么用「叠一层」而不是改各分支的 BoxDecoration：
/// * 卡片/药丸在主题/液态/模糊/灰色各分支里的 border 表达式都不一样，逐个改容易漏；
/// * 关闭边框时**必须与原状完全一致** —— 这里直接原样返回 child（连 DecoratedBox
///   都不建），不会有任何像素或布局差异。
///
/// 开启时用 [DecorationPosition.foreground] 把同圆角描边画在 child **之上**：
/// * 纯绘制层、不参与布局（RenderDecoratedBox 原样透传约束），因此不会像 Stack
///   那样把原本靠父级紧约束撑满的卡片/药丸放开成 loose 约束而缩水；
/// * 画在最上层，所以无论对应分支是纯色、BackdropFilter 还是 oc_liquid_glass
///   shader，边框都可见，且完全不依赖 shader 的输出；
/// * 不需要 IgnorePointer：DecoratedBox 本身不拦截命中测试。
Widget withConfigurableBorder(
  BuildContext context,
  Widget child, {
  required BorderRadius radius,
}) {
  final BorderStyleCfg cfg = borderStyleOf(context);
  // 未开启 / 宽度非正 → 原样返回调用方原有的渲染结果。
  // 绝不画 width:0 的描边：那会多出一个绘制层（且 strokeWidth 0 在部分后端
  // 仍按发丝线渲染），破坏「关闭时与改动前像素一致」的约定。
  if (!cfg.enabled || cfg.width <= 0) return child;
  return DecoratedBox(
    position: DecorationPosition.foreground,
    decoration: BoxDecoration(
      borderRadius: radius,
      border: Border.all(
        color: Color(cfg.color).withValues(
          alpha: Color(cfg.color).a * MobileGlassFade.opacityOf(context),
        ),
        width: cfg.width,
      ),
    ),
    child: child,
  );
}

/// Skia 兼容的液态玻璃受光层，通常绘制在内容之下。
///
/// 薄层方向性柔光、外缘镜面反光和内缘回光均只使用白色透明渐变，
/// 不绘制黑色轮廓、不增加离屏滤镜。光源从左上平滑移动到右下。
///
/// 所有透明度都乘 [opacity]，cardOpacity=0 时只剩纯背景模糊。
/// 高光强度 / 位置 / 边缘光三项由「设置 → 样式 → 玻璃细节」控制
/// （[highlight] / [lightPos] / [edge]），默认值为 1.0 / 0.0 / 1.0。
class LiquidGlassPainter extends CustomPainter {
  final BorderRadius borderRadius;
  final double opacity;

  /// 高光强度倍率（0~1.6）
  final double highlight;

  /// 高光位置（0 = 左上受光，1 = 右下受光）
  final double lightPos;

  /// 边缘光强度倍率（0~2）：同时作用于倒角棱线与内圈亮线
  final double edge;

  const LiquidGlassPainter({
    required this.borderRadius,
    this.opacity = 1.0,
    this.highlight = 1.0,
    this.lightPos = 0.0,
    this.edge = 1.0,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (size.shortestSide < 12) return;
    final o = opacity.clamp(0.0, 1.0);
    if (o <= 0.001) return;
    final h = highlight.clamp(0.0, 1.6);
    final e = edge.clamp(0.0, 2.0);
    final p = lightPos.clamp(0.0, 1.0);
    // 高光与边缘光都被关掉时不必建绘制层。
    if (h <= 0.001 && e <= 0.001) return;

    final rrect = RRect.fromRectAndCorners(
      Offset.zero & size,
      topLeft: borderRadius.topLeft,
      topRight: borderRadius.topRight,
      bottomLeft: borderRadius.bottomLeft,
      bottomRight: borderRadius.bottomRight,
    );
    canvas.save();
    canvas.clipRRect(rrect);

    // Rotate the light without collapsing its direction at the midpoint.
    final angle = -3 * math.pi / 4 + p * math.pi;
    final light = Alignment(math.cos(angle), math.sin(angle));
    final opposite = Alignment(-light.x, -light.y);
    final rect = rrect.outerRect;
    if (h > 0.001) {
      canvas.drawRRect(
        rrect,
        Paint()
          ..shader = LinearGradient(
            begin: light,
            end: opposite,
            colors: [
              Colors.white.withValues(alpha: 0.16 * h * o),
              Colors.white.withValues(alpha: 0.025 * h * o),
              Colors.white.withValues(alpha: 0),
            ],
            stops: const [0, 0.24, 0.60],
          ).createShader(rect),
      );
    }
    if (e > 0.001) {
      // A bright incident rim and weaker transmitted rim imply thickness
      // without a dark outline or four isolated corner blobs.
      canvas.drawRRect(
        rrect.deflate(0.75),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.15
          ..shader = LinearGradient(
            begin: light,
            end: opposite,
            colors: [
              Colors.white.withValues(alpha: (0.52 * e * o).clamp(0, 1)),
              Colors.white.withValues(alpha: 0.035 * e * o),
              Colors.white.withValues(alpha: 0.22 * e * o),
            ],
            stops: const [0, 0.58, 1],
          ).createShader(rect),
      );
      canvas.drawRRect(
        rrect.deflate(2.4),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7
          ..shader = LinearGradient(
            begin: light,
            end: opposite,
            colors: [
              Colors.white.withValues(alpha: 0),
              Colors.white.withValues(alpha: 0.025 * e * o),
              Colors.white.withValues(alpha: 0.16 * e * o),
            ],
            stops: const [0, 0.55, 1],
          ).createShader(rect),
      );
    }

    canvas.restore();
  }

  @override
  bool shouldRepaint(LiquidGlassPainter old) =>
      old.borderRadius != borderRadius ||
      old.opacity != opacity ||
      old.highlight != highlight ||
      old.lightPos != lightPos ||
      old.edge != edge;
}

/// Fades a group of pills without putting their backdrop filters in an
/// opacity saveLayer or replacing their stateful contents with flat replicas.
/// Surfaces fade their foreground and blur independently in the parent scene.
class MobileGlassFade extends InheritedWidget {
  const MobileGlassFade({
    super.key,
    required this.opacity,
    required super.child,
  }) : assert(opacity >= 0 && opacity <= 1);

  final double opacity;

  static MobileGlassFade? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MobileGlassFade>();

  static double opacityOf(BuildContext context) =>
      maybeOf(context)?.opacity ?? 1;

  @override
  bool updateShouldNotify(MobileGlassFade oldWidget) =>
      opacity != oldWidget.opacity;
}

/// Neutral glass shared by floating mobile pills and navigation tracks.
/// The structural rim stays visible with decorative lighting turned off.
class MobileGlassSurface extends StatefulWidget {
  const MobileGlassSurface({
    super.key,
    required this.borderRadius,
    required this.tuning,
    required this.opacity,
    required this.liquid,
    this.accent,
    this.translucent = false,
    this.backdropLens,
    required this.child,
  });

  final BorderRadius borderRadius;
  final GlassTuning tuning;
  final double opacity;
  final bool liquid;
  final Color? accent;

  /// Clear navigation glass with one delicate rim; high contrast stays opaque.
  final bool translucent;

  /// Optional live optical layer painted before the translucent foreground.
  final Widget? backdropLens;
  final Widget child;

  @override
  State<MobileGlassSurface> createState() => _MobileGlassSurfaceState();
}

class _MobileGlassSurfaceState extends State<MobileGlassSurface> {
  Widget? _cached;
  Object? _signature;

  Object _sigFor(BuildContext context) => Object.hash(
    widget.borderRadius,
    widget.tuning.blur,
    widget.tuning.highlight,
    widget.tuning.lightPos,
    widget.tuning.edge,
    widget.tuning.tintScale,
    widget.opacity,
    widget.liquid,
    widget.translucent,
    widget.backdropLens,
    widget.accent?.toARGB32(),
    widget.child,
    Theme.of(context).brightness,
    mobileGlassEffectsReducedOf(context),
    MediaQuery.highContrastOf(context),
  );

  @override
  Widget build(BuildContext context) {
    final signature = _sigFor(context);
    if (_cached != null && _signature == signature) return _cached!;
    _signature = signature;
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    final highContrast = MediaQuery.highContrastOf(context);
    final reduced = mobileGlassEffectsReducedOf(context);
    final neutral = dark
        ? AppNeutralSurface.darkBackground
        : const Color(0xFFFAFAFA);
    final accentNeutral = dark
        ? AppNeutralSurface.darkBackground
        : const Color(0xFFF8FAFA);
    final baseTint = widget.accent == null || highContrast
        ? neutral
        : Color.lerp(accentNeutral, widget.accent, 0.14)!;
    final op = widget.opacity.clamp(0.0, 1.0);
    final t = widget.tuning.tintScale.clamp(0.0, 1.8);

    if (widget.translucent && !highContrast) {
      // A cool reflected wash lets the actual scene supply the glass colour.
      // This path owns its optical edge once, without the shared double rim.
      final wash = widget.accent == null
          ? const Color(0xFFEAF2FF)
          : Color.lerp(const Color(0xFFEAF2FF), widget.accent, 0.06)!;
      final density = op * (0.75 + t * 0.18);
      _cached = LiquidGlassBackdrop(
        borderRadius: widget.borderRadius,
        sigma: mobileGlassSigma(widget.tuning.blur * 0.5),
        tuning: widget.tuning,
        opacity: op,
        subtleRim: true,
        backdropLens: widget.backdropLens,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: widget.borderRadius,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                wash.withValues(alpha: (dark ? 0.14 : 0.22) * density),
                wash.withValues(alpha: (dark ? 0.025 : 0.045) * density),
                wash.withValues(alpha: (dark ? 0.07 : 0.12) * density),
              ],
              stops: const [0, 0.52, 1],
            ),
          ),
          child: CustomPaint(child: widget.child),
        ),
      );
      return _cached!;
    }

    // Accessibility contrast must not depend on the user's transparency. The
    // liquid gradient can otherwise become fully clear with opacity/clarity at
    // their extremes, even though high contrast already disables its blur.
    if (!widget.liquid || highContrast) {
      final density = (dark ? 0.80 : 0.74) * op * (0.85 + t * 0.12);
      final alpha = highContrast
          ? 1.0
          : density.clamp(dark ? 0.72 : 0.68, dark ? 0.92 : 0.90);
      _cached = LiquidGlassBackdrop(
        borderRadius: widget.borderRadius,
        sigma: mobileGlassSigma(
          widget.tuning.blur,
          max: kMobileFloatingGlassMaxSigma,
        ),
        mobileMaxSigma: kMobileFloatingGlassMaxSigma,
        tuning: widget.tuning,
        opacity: op,
        shadow: null,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: baseTint.withValues(alpha: alpha),
            borderRadius: widget.borderRadius,
          ),
          // Match the liquid branch so high-contrast changes retain contents.
          child: CustomPaint(child: widget.child),
        ),
      );
      return _cached!;
    }

    final topA = ((dark ? 86 : 118) * op * (0.75 + t * 0.18)).round().clamp(
      0,
      255,
    );
    final midA = ((dark ? 52 : 74) * op * (0.75 + t * 0.18)).round().clamp(
      0,
      255,
    );
    final botA = ((dark ? 34 : 52) * op * (0.75 + t * 0.18)).round().clamp(
      0,
      255,
    );
    final body = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: widget.borderRadius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            baseTint.withAlpha(topA),
            baseTint.withAlpha(midA),
            baseTint.withAlpha(botA),
          ],
          stops: const [0.0, 0.52, 1.0],
        ),
        border: Border.all(
          color: Colors.white.withValues(
            alpha:
                (dark ? 0.18 : 0.22) * widget.tuning.edge.clamp(0.0, 2.0) * op,
          ),
          width: 0.7,
        ),
      ),
      child: CustomPaint(
        foregroundPainter: LiquidGlassPainter(
          borderRadius: widget.borderRadius,
          opacity: op,
          highlight: reduced
              ? widget.tuning.highlight * 0.45
              : widget.tuning.highlight,
          lightPos: widget.tuning.lightPos,
          edge: reduced ? widget.tuning.edge * 0.6 : widget.tuning.edge,
        ),
        child: widget.child,
      ),
    );
    _cached = LiquidGlassBackdrop(
      borderRadius: widget.borderRadius,
      sigma: mobileGlassSigma(
        widget.tuning.blur,
        max: kMobileFloatingGlassMaxSigma,
      ),
      mobileMaxSigma: kMobileFloatingGlassMaxSigma,
      tuning: widget.tuning,
      opacity: op,
      shadow: null,
      child: body,
    );
    return _cached!;
  }
}

/// Draw the contour directly and leave the content area free of reflections.
class _MobileGlassRimPainter extends CustomPainter {
  const _MobileGlassRimPainter({
    required this.borderRadius,
    required this.brightness,
    required this.highContrast,
    required this.lighting,
    required this.tuning,
    required this.opacity,
    this.subtle = false,
  });

  final BorderRadius borderRadius;
  final Brightness brightness;
  final bool highContrast;
  final bool lighting;
  final GlassTuning tuning;
  final double opacity;
  final bool subtle;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.shortestSide < 8) return;
    final rect = Offset.zero & size;
    final shape = borderRadius.toRRect(rect).scaleRadii();
    if (subtle && !highContrast) {
      final shine = (tuning.highlight * tuning.edge * opacity).clamp(0.0, 1.0);
      final angle =
          -3 * math.pi / 4 + tuning.lightPos.clamp(0.0, 1.0) * math.pi;
      final light = Alignment(math.cos(angle), math.sin(angle));
      final rim = LinearGradient(
        begin: light,
        end: Alignment(-light.x, -light.y),
        colors: [
          Colors.white.withValues(alpha: 0.30 * shine),
          Colors.white.withValues(alpha: 0.045 * shine),
          Colors.white.withValues(alpha: 0),
          const Color(0xFFE2EDFF).withValues(alpha: 0.14 * shine),
        ],
        stops: const [0, 0.20, 0.64, 1],
      ).createShader(rect);
      canvas.drawRRect(
        shape.deflate(0.35),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.65
          ..shader = rim,
      );
      rim.dispose();
      if (lighting && shine > 0.001) {
        // Short, feathered reflections imply thickness without a second outline.
        final reflection = Path()
          ..moveTo(size.width * 0.16, 2.3)
          ..cubicTo(
            size.width * 0.33,
            0.9,
            size.width * 0.53,
            2.8,
            size.width * 0.74,
            1.8,
          );
        canvas.save();
        canvas.clipRRect(shape);
        canvas.drawPath(
          reflection,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5)
            ..color = Colors.white.withValues(alpha: 0.16 * shine),
        );
        canvas.restore();
      }
      return;
    }
    final dark = brightness == Brightness.dark;
    final width = highContrast ? 1.5 : 1.0;
    final ink = dark ? Colors.white : Colors.black;
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = ink.withValues(
        alpha: highContrast ? 0.75 : (dark ? 0.19 : 0.16),
      );
    // Structural edge and directional light share one contour. A second inset
    // stroke makes these small controls read as glossy nested capsules.
    final shine = (tuning.highlight * tuning.edge * opacity).clamp(0.0, 1.0);
    final angle = -3 * math.pi / 4 + tuning.lightPos.clamp(0.0, 1.0) * math.pi;
    final light = Alignment(math.cos(angle), math.sin(angle));
    final shader = lighting && shine >= 0.01
        ? LinearGradient(
            begin: light,
            end: Alignment(-light.x, -light.y),
            colors: [
              // 一像素定向高光：受光侧接近 rgba(255,255,255,0.72)。
              Color.alphaBlend(
                Colors.white.withValues(alpha: 0.72 * shine),
                stroke.color,
              ),
              stroke.color.withValues(alpha: stroke.color.a * 0.65),
            ],
            stops: const [0, 0.80],
          ).createShader(rect)
        : null;
    stroke.shader = shader;
    canvas.drawRRect(shape.deflate(width / 2), stroke);
    shader?.dispose();
  }

  @override
  bool shouldRepaint(_MobileGlassRimPainter old) =>
      old.borderRadius != borderRadius ||
      old.brightness != brightness ||
      old.highContrast != highContrast ||
      old.lighting != lighting ||
      old.tuning != tuning ||
      old.opacity != opacity ||
      old.subtle != subtle;
}

/// Selection on a mobile glass track uses one paint-only inset. The track
/// already samples the backdrop, so the moving indicator never filters it again.
class MobileGlassSelection extends StatelessWidget {
  const MobileGlassSelection({
    super.key,
    required this.radius,
    this.style,
    this.translucent = false,
    this.activation = 0,
  });

  final double radius;
  final String? style;

  /// Floating navigation can show the already-filtered background through its
  /// selection. Other mobile controls retain their existing solid material.
  final bool translucent;

  /// Let the clear pressure lens show through the resting selection wash.
  final double activation;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final style =
        this.style ??
        context.select<AppState?, String>(
          (state) => state?.config.selectionIndicatorStyle ?? 'theme',
        );
    final highContrast = MediaQuery.highContrastOf(context);
    final dark = scheme.brightness == Brightness.dark;
    final neutral = dark ? const Color(0xFF474747) : const Color(0xFFE5E5E5);
    final color = highContrast
        ? neutral
        : switch (style) {
            'liquid' => neutral.withValues(alpha: 0.82),
            'blur' => neutral.withValues(alpha: 0.95),
            'outline' => null,
            // 「主题」遮罩也保持中性：动态取色（莫奈）不混进玻璃选中片。
            _ => neutral.withValues(alpha: 0.90),
          };
    final outlined = style == 'outline';
    final glass = translucent && !highContrast;
    final strength =
        (outlined ? 0.55 : (style == 'blur' ? 1.1 : 1.0)) *
        (1 - 0.50 * activation.clamp(0.0, 1.0));
    final border = Border.all(
      color: scheme.onSurface.withValues(
        alpha: highContrast ? 1 : (outlined ? 0.65 : 0.24),
      ),
      width: highContrast ? 2 : (outlined ? 1.25 : 1),
    );
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: glass ? null : color,
          borderRadius: BorderRadius.circular(radius),
          border: glass ? null : border,
          gradient: glass
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    Colors.white.withValues(
                      alpha: (dark ? 0.18 : 0.30) * strength,
                    ),
                    Colors.white.withValues(
                      alpha: (dark ? 0.06 : 0.12) * strength,
                    ),
                    const Color(0xFFEDF4FF)
                        .withValues(alpha: (dark ? 0.12 : 0.22) * strength),
                  ],
                  stops: const [0, 0.6, 1],
                )
              : null,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }
}

// The live filter and optional shadow are removed for accessibility modes.
// Keep the real contents in one keyed subtree so their State/focus survives
// reparenting through these render-only layers.
class _MobileGlassBackdrop extends StatefulWidget {
  const _MobileGlassBackdrop({required this.surface, required this.tuning});

  final LiquidGlassBackdrop surface;
  final GlassTuning tuning;

  @override
  State<_MobileGlassBackdrop> createState() => _MobileGlassBackdropState();
}

class _MobileGlassBackdropState extends State<_MobileGlassBackdrop> {
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) => widget.surface._buildMobile(
    context,
    widget.tuning,
    KeyedSubtree(key: _contentKey, child: widget.surface.child),
  );
}

/// Desktop uses its prewarmed lightweight shader where available. Mobile uses
/// a subdued rim and a single live, clipped blur when effects are enabled.
class LiquidGlassBackdrop extends StatelessWidget {
  final BorderRadius borderRadius;

  /// 背景模糊 σ。在容器边界统一处理平台 clamp（桌面端限 8）。
  /// 传 null 时取自「设置 → 样式 → 玻璃细节」的模糊度。
  final double? sigma;

  /// 显式调参供无 Provider 的公共表面使用；未传时安全订阅配置。
  final GlassTuning? tuning;
  final double opacity;
  final BoxShadow? shadow;
  final Widget child;

  /// 移动端模糊 σ 上限（默认 8；悬浮药丸 / 底栏传 [kMobileFloatingGlassMaxSigma]）。
  final double mobileMaxSigma;

  /// Navigation supplies its own clear wash and needs only one faint optical edge.
  final bool subtleRim;

  /// Kept outside the foreground opacity/saveLayer so it samples the live scene.
  final Widget? backdropLens;

  const LiquidGlassBackdrop({
    super.key,
    required this.borderRadius,
    this.sigma,
    this.tuning,
    this.opacity = 1.0,
    this.shadow,
    this.mobileMaxSigma = 8.0,
    this.subtleRim = false,
    this.backdropLens,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    // 高光 / 位置 / 边缘光统一从配置读，调用方无需逐个透传。
    final tuning = this.tuning ?? glassTuningOf(context);
    if (isMobilePlatform) {
      return _MobileGlassBackdrop(surface: this, tuning: tuning);
    }
    final resizing = DesktopResizeScope.isResizingOf(context);
    final fadeScope = MobileGlassFade.maybeOf(context);
    final fade = fadeScope?.opacity ?? 1;
    final resolvedSigma = resizing
        ? 0.0
        : effectiveGlassSigma(sigma ?? tuning.blur) * fade;
    // 图层算法注意（Skia/Windows 实测相关）：
    // 1. 这里绝不能再包 RepaintBoundary。BackdropFilter 的输入（背后场景）
    //    在 Skia 下会被光栅缓存——若外层有 RepaintBoundary，玻璃自身内容
    //    不变时引擎直接复用上一次的滤波快照，背后的文字滚动后玻璃里仍是
    //    旧文字残影、且与当前位置的背景对不上。Flutter 官方 BackdropFilter
    //    用法（CupertinoNavBar 等）外层都不加 RepaintBoundary。
    // 2. 光影画笔用 painter（内容之下）而非 foregroundPainter（内容之上）：
    //    大半径镜面光斑叠在文字上会形成「玻璃里有东西」的脏观感。
    final corner = borderRadius.topLeft;
    final uniformCircular =
        corner.x == corner.y &&
        borderRadius.topRight == corner &&
        borderRadius.bottomLeft == corner &&
        borderRadius.bottomRight == corner;
    final standard =
        _isDesktopGlassPlatform &&
        _desktopGlassReady &&
        opacity > 0.001 &&
        uniformCircular &&
        !MediaQuery.highContrastOf(context);
    Widget glass = standard
        ? ClipRRect(
            borderRadius: borderRadius,
            child: lgw.LightweightLiquidGlass(
              shape: lgw.LiquidRoundedRectangle(borderRadius: corner.x),
              // The child already supplies tint and clarity; do not double-fill.
              // No backgroundKey: live blur, no toImage capture or fake refraction.
              settings: lgw.LiquidGlassSettings(
                glassColor: Colors.transparent,
                // Tint is owned by the child. Avoid the shader's adaptive
                // black frost floor and default all-over interactive glow.
                bodyMode: lgw.GlassBodyMode.clear,
                glowIntensity: 0,
                thickness: 10 * fade,
                fresnelStrength:
                    0.35 * tuning.edge * opacity.clamp(0.0, 1.0) * fade,
                blur: resolvedSigma,
                lightAngle:
                    math.pi / 2 + tuning.lightPos.clamp(0.0, 1.0) * math.pi,
                lightIntensity:
                    0.5 *
                    tuning.highlight.clamp(0.0, 1.6) *
                    opacity.clamp(0.0, 1.0) *
                    fade,
                rimLight:
                    tuning.edge.clamp(0.0, 2.0) *
                    opacity.clamp(0.0, 1.0) *
                    fade,
                saturation: 1,
                // Keep native shader absorption/shading from drawing dark rims.
                edgeAbsorption: 0,
                rimShade: 0,
                rimShadeEnds: 0,
              ),
              child: fadeScope == null
                  ? child
                  : Opacity(opacity: fade, child: child),
            ),
          )
        : ClipRRect(
            borderRadius: borderRadius,
            child: BackdropFilter(
              enabled: resolvedSigma > 0,
              filter: cachedGlassBlur(resolvedSigma),
              child: Opacity(
                opacity: fade,
                child: CustomPaint(
                  painter: LiquidGlassPainter(
                    borderRadius: borderRadius,
                    opacity: opacity,
                    highlight: tuning.highlight * (subtleRim ? 0.12 : 1),
                    lightPos: tuning.lightPos,
                    edge: tuning.edge * (subtleRim ? 0.7 : 1),
                  ),
                  child: child,
                ),
              ),
            ),
          );
    final shadow = this.shadow;
    if (shadow != null) {
      glass = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: [
            shadow.copyWith(
              color: shadow.color.withValues(alpha: shadow.color.a * fade),
            ),
          ],
        ),
        child: glass,
      );
    }
    if (fadeScope == null) return glass;
    // The standard shader has a fixed rim alpha floor. Hide painting completely
    // at zero, while preserving layout, State and the live filter identities.
    // Visibility with maintainSize uses a paint gate, not an opacity saveLayer.
    return Visibility(
      visible: fade > 0,
      maintainState: true,
      maintainAnimation: true,
      maintainSize: true,
      child: glass,
    );
  }

  Widget _buildMobile(
    BuildContext context,
    GlassTuning tuning,
    Widget content,
  ) {
    final reduced = mobileGlassEffectsReducedOf(context);
    final fade = MobileGlassFade.opacityOf(context);
    final resolvedSigma = reduced
        ? 0.0
        : mobileGlassSigma(sigma ?? tuning.blur, max: mobileMaxSigma);
    Widget surface = CustomPaint(
      foregroundPainter: _MobileGlassRimPainter(
        borderRadius: borderRadius,
        brightness: Theme.of(context).brightness,
        highContrast: MediaQuery.highContrastOf(context),
        lighting: !reduced,
        tuning: tuning,
        opacity: opacity,
        subtle: subtleRim,
      ),
      child: content,
    );
    // Only the painted foreground enters an opacity layer. The live filter
    // keeps sampling the parent scene, including while the pill fades away.
    surface = Opacity(opacity: fade, child: surface);
    final lens = backdropLens;
    if (lens != null && !reduced && fade == 1) {
      surface = Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(child: ExcludeSemantics(child: lens)),
          ),
          surface,
        ],
      );
    }
    surface = ClipRRect(
      borderRadius: borderRadius,
      child: resolvedSigma == 0
          ? surface
          : BackdropFilter(
              enabled: fade > 0,
              filter: cachedGlassBlur(resolvedSigma * fade),
              child: surface,
            ),
    );
    final shadow = this.shadow;
    if (reduced || shadow == null) return surface;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(
              alpha: shadow.color.a.clamp(0.0, 0.24) * fade,
            ),
            blurRadius: shadow.blurRadius.clamp(0.0, 24.0),
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: surface,
    );
  }
}
