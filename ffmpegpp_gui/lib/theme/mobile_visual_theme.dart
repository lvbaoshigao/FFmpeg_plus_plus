import 'package:material_ui/material_ui.dart';

import 'app_control_style.dart';
import 'app_design_tokens.dart';
import 'app_neutral_surface.dart';
import 'app_semantic_colors.dart';

/// Shared Miuix preset roles, applied to every platform by AppTheme.
/// Reference: https://github.com/Xocio/ZeroUI/blob/main/kit/src/main/java/com/zeroui/kit/theme/ZeroTokens.kt
/// Neutral surfaces are this app's choice; accent, fonts and materials stay independent.
@immutable
class MobileVisualTheme extends ThemeExtension<MobileVisualTheme> {
  const MobileVisualTheme({this.enabled = false});
  final bool enabled;
  double get menuRadius => AppDesignTokens.menuRadius;
  double bubbleRadius(double fallback) => enabled ? 20 : fallback;

  /// 卡片 / 面板圆角。
  ///
  /// ZeroUI 的可见差异主要在「表面变中性 + 圆角整体变大一档」：
  /// 中性表面在暗色下只差几个 RGB 点，光靠它用户会觉得「切了没反应」；
  /// 圆角 16 → 22 是全站一眼能看出来的那部分。药丸不加（44 高的胶囊要
  /// 保持正圆，半径一变大就变成圆角矩形）。
  double cardRadius(double base) => enabled ? base + 6 : base;

  static MobileVisualTheme of(BuildContext context) =>
      Theme.of(context).extension<MobileVisualTheme>() ??
      const MobileVisualTheme();

  ThemeData applyTo(ThemeData base) {
    if (!enabled) return base;
    final scheme = base.colorScheme;
    final page = AppNeutralSurface.background(scheme.brightness);
    final card = AppNeutralSurface.card(scheme.brightness);
    final cardHigh = AppNeutralSurface.cardHigh(scheme.brightness);
    final input = AppNeutralSurface.input(scheme.brightness);
    // Dialogs use the neutral "card high" role in both brightnesses; a warm
    // charcoal here tinted every Miuix dialog yellow in dark mode.
    final modalSurface = cardHigh.withValues(
      alpha: base.dialogTheme.backgroundColor?.a ?? 1,
    );
    final neutralScheme = scheme.copyWith(
      surface: page,
      surfaceContainer: card,
      surfaceContainerLowest: page,
      surfaceContainerLow: card,
      // High / Highest 必须分两档：对话框取 High、输入框填充取 Highest，
      // 同色会让浮层与卡片糊成一片（暗色下只剩描边可辨）。
      surfaceContainerHigh: cardHigh,
      surfaceContainerHighest: input,
    );
    ButtonStyle remap(
      ButtonStyle? original, {
      bool emphasized = false,
      bool icon = false,
      bool outlined = false,
      AppControlAppearance appearance = AppControlAppearance.surface,
    }) => (original ?? const ButtonStyle()).merge(
      AppControlStyle.buttonStyle(
        neutralScheme,
        emphasized: emphasized,
        icon: icon,
        outlined: outlined,
        appearance: appearance,
      ),
    );
    final menuColor = WidgetStatePropertyAll(
      base.popupMenuTheme.color ?? cardHigh,
    );
    return base.copyWith(
      colorScheme: neutralScheme,
      scaffoldBackgroundColor: page,
      cardTheme: base.cardTheme.copyWith(
        color: card,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(
            cardRadius(AppDesignTokens.cardRadius),
          ),
        ),
      ),
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: input,
      ),
      dropdownMenuTheme: base.dropdownMenuTheme.copyWith(
        inputDecorationTheme: base.dropdownMenuTheme.inputDecorationTheme
            ?.copyWith(fillColor: input),
        menuStyle: (base.dropdownMenuTheme.menuStyle ?? const MenuStyle())
            .copyWith(backgroundColor: menuColor),
      ),
      // Native controls resolve their style from the final neutral scheme.
      // Updating ColorScheme alone leaves old closures baked into ButtonStyle.
      textButtonTheme: TextButtonThemeData(
        style: remap(
          base.textButtonTheme.style,
          appearance: AppControlAppearance.flat,
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: remap(
          base.iconButtonTheme.style,
          icon: true,
          appearance: AppControlAppearance.flat,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: remap(base.elevatedButtonTheme.style),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: remap(base.filledButtonTheme.style, emphasized: true),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: remap(base.outlinedButtonTheme.style, outlined: true),
      ),
      chipTheme: base.chipTheme.copyWith(
        color: WidgetStateProperty.resolveWith(
          (states) => AppControlStyle.surface(
            neutralScheme,
            selected: states.contains(WidgetState.selected),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: remap(base.segmentedButtonTheme.style, outlined: true).copyWith(
          backgroundColor: WidgetStateProperty.resolveWith(
            (states) => states.contains(WidgetState.selected)
                ? AppControlStyle.surface(neutralScheme, selected: true)
                : Colors.transparent,
          ),
        ),
      ),
      menuTheme: MenuThemeData(
        style: (base.menuTheme.style ?? const MenuStyle()).copyWith(
          backgroundColor: menuColor,
        ),
      ),
      // 下面这几个主题的底色是**在 AppTheme 构建时**用 fromSeed 的 scheme
      // 烘死的，只改 colorScheme 不会让它们跟着变（典型症状：Miuix 下卡片已经
      // 是中性灰，对话框/弹出菜单却还是带主题色调的旧色）。
      dialogTheme: base.dialogTheme.copyWith(backgroundColor: modalSurface),
      datePickerTheme: base.datePickerTheme.copyWith(
        backgroundColor: modalSurface,
        headerBackgroundColor: modalSurface,
      ),
      timePickerTheme: base.timePickerTheme.copyWith(
        backgroundColor: modalSurface,
      ),
      popupMenuTheme: base.popupMenuTheme.copyWith(
        color: base.popupMenuTheme.color ?? cardHigh,
      ),
      bottomSheetTheme: base.bottomSheetTheme.copyWith(backgroundColor: card),
      extensions: [
        ...base.extensions.values.where(
          (e) => e is! MobileVisualTheme && e is! AppSemantic,
        ),
        // 语义中性容器也依赖表面配色，不能继续携带替换前的旧实例。
        if (base.extension<AppSemantic>() != null)
          AppSemantic.ofScheme(neutralScheme),
        this,
      ],
    );
  }

  @override
  MobileVisualTheme copyWith({bool? enabled}) =>
      MobileVisualTheme(enabled: enabled ?? this.enabled);

  @override
  MobileVisualTheme lerp(covariant MobileVisualTheme? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
