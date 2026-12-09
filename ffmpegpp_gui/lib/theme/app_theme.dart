import 'dart:io' show Platform;

import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import '../platform/app_platform.dart';
import '../widgets/app_slider.dart' show appSliderThemeFor;
import '../widgets/app_switch.dart'
    show appSwitchThemeFor, AppSwitchThemeAdaptation;
import 'app_accent_surface.dart';
import 'app_control_style.dart';
import 'app_design_tokens.dart';
import 'app_page_transitions.dart';
import 'app_press_feedback.dart';
import 'app_semantic_colors.dart';
import 'app_surface_style.dart';
import 'app_theme_presets.dart';
import 'mobile_visual_theme.dart';

class AppTheme {
  static const int defaultSeedColor = 0xFF5E6AD2;

  static final String monoFont = Platform.isWindows ? 'Consolas' : 'monospace';

  /// seedColor 为用户自定义主题色；dynamicSeed 非空时（Android Monet
  /// 动态取色）覆盖它作为种子色，使用与系统 Material You 一致的
  /// tonalSpot 方案生成整套配色。
  static ThemeData dark({
    int seedColor = defaultSeedColor,
    String fontFamily = '',
    double fontSize = 14.0,
    int fontWeight = 400,
    int? dynamicSeed,
    bool useThemeColor = true,
    bool predictiveBack = true,
    String glassEffect = 'liquid',
    String? menuEffect,
    AppThemePreset? themePreset,
  }) {
    final scheme = _colorScheme(
      brightness: Brightness.dark,
      seedColor: seedColor,
      dynamicSeed: dynamicSeed,
      useThemeColor: useThemeColor,
    );
    final theme = _build(
      scheme,
      fontFamily,
      fontSize,
      fontWeight,
      predictiveBack: predictiveBack,
      glassEffect: themePreset?.glassEffect ?? glassEffect,
      menuEffect: menuEffect,
      useThemeColor: useThemeColor,
    );
    return MobileVisualTheme(enabled: themePreset == AppThemePreset.miuix)
        .applyTo(theme);
  }

  static ThemeData light({
    int seedColor = defaultSeedColor,
    String fontFamily = '',
    double fontSize = 14.0,
    int fontWeight = 400,
    int? dynamicSeed,
    bool useThemeColor = true,
    bool predictiveBack = true,
    String glassEffect = 'liquid',
    String? menuEffect,
    AppThemePreset? themePreset,
  }) {
    final scheme = _colorScheme(
      brightness: Brightness.light,
      seedColor: seedColor,
      dynamicSeed: dynamicSeed,
      useThemeColor: useThemeColor,
    );
    final theme = _build(
      scheme,
      fontFamily,
      fontSize,
      fontWeight,
      predictiveBack: predictiveBack,
      glassEffect: themePreset?.glassEffect ?? glassEffect,
      menuEffect: menuEffect,
      useThemeColor: useThemeColor,
    );
    return MobileVisualTheme(enabled: themePreset == AppThemePreset.miuix)
        .applyTo(theme);
  }

  static ColorScheme _colorScheme({
    required Brightness brightness,
    required int seedColor,
    required int? dynamicSeed,
    required bool useThemeColor,
  }) => ColorScheme.fromSeed(
    seedColor: useThemeColor
        ? Color(dynamicSeed ?? seedColor)
        : const Color(0xFF777777),
    brightness: brightness,
    // Turning off accent color must also neutralize selections and focus.
    // Restoring the default seed here made glass controls permanently blue.
    dynamicSchemeVariant: useThemeColor
        ? DynamicSchemeVariant.tonalSpot
        : DynamicSchemeVariant.monochrome,
  );

  static ThemeData _build(
    ColorScheme scheme,
    String fontFamily,
    double fontSize,
    int fontWeight, {
    bool predictiveBack = true,
    String glassEffect = 'liquid',
    String? menuEffect,
    bool useThemeColor = true,
  }) {
    scheme = AppDesignTokens.applySurfaces(scheme);
    final glassControls = AppSurfaceTheme(effect: glassEffect).isTranslucent;
    // Glass takes its color from the scene. Ordinary input, focus and state
    // controls remain monochrome; prominent actions and content may use accent.
    final controlScheme = glassControls
        ? AppDesignTokens.applySurfaces(
            ColorScheme.fromSeed(
              seedColor: const Color(0xFF777777),
              brightness: scheme.brightness,
              dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
            ),
          )
        : scheme;
    final menuSurfaceEffect = AppSurfaceTheme.normalize(
      menuEffect ?? glassEffect,
    );
    final menuSurface = menuSurfaceEffect == 'theme' && useThemeColor
        ? AppDesignTokens.menuSurface(scheme)
        : menuSurfaceEffect == 'blur'
        ? AppDesignTokens.contentHigh(scheme.brightness)
        : AppDesignTokens.content(scheme.brightness);
    final isDark = scheme.brightness == Brightness.dark;
    const minimumControl = AppDesignTokens.minimumTouchTarget;
    const controlSize = WidgetStatePropertyAll(
      Size(minimumControl, minimumControl),
    );
    final targetSize = isMobilePlatform
        ? MaterialTapTargetSize.padded
        : MaterialTapTargetSize.shrinkWrap;
    // 字号缩放统一交给 app.dart 里的 MediaQuery.textScaler（TextScaler.linear(fontSize/14)），
    // 这里不能再 `sz * scale`，否则字号会被乘两次（默认 17 号会渲染成约 20.6px）。
    final w = _fw(fontWeight);
    final base = ThemeData.fallback().textTheme;
    TextStyle s(TextStyle? b, double sz, {bool heading = false}) =>
        (b ?? const TextStyle()).copyWith(
          fontSize: sz,
          fontWeight: heading && w.value < FontWeight.w600.value
              ? FontWeight.w600
              : w,
          height: heading ? 1.25 : 1.4,
          color: scheme.onSurface,
        );

    final tt = base.copyWith(
      displayLarge: s(base.displayLarge, 57, heading: true),
      displayMedium: s(base.displayMedium, 45, heading: true),
      displaySmall: s(base.displaySmall, 36, heading: true),
      headlineLarge: s(base.headlineLarge, 32, heading: true),
      headlineMedium: s(base.headlineMedium, 28, heading: true),
      headlineSmall: s(base.headlineSmall, 24, heading: true),
      titleLarge: s(base.titleLarge, 22, heading: true),
      titleMedium: s(base.titleMedium, 16, heading: true),
      titleSmall: s(base.titleSmall, 14, heading: true),
      bodyLarge: s(base.bodyLarge, 16),
      bodyMedium: s(base.bodyMedium, 14),
      bodySmall: s(base.bodySmall, 12),
      labelLarge: s(base.labelLarge, 14),
      labelMedium: s(base.labelMedium, 12),
      labelSmall: s(base.labelSmall, 11),
    );

    final fallback = Platform.isWindows
        ? const ['Microsoft YaHei', 'SimHei', 'SimSun', 'KaiTi', 'sans-serif']
        : Platform.isMacOS
        ? const [
            'PingFang SC',
            'Hiragino Sans GB',
            'SF Pro Text',
            'Menlo',
            'sans-serif',
          ]
        : const [
            'Noto Sans CJK SC',
            'WenQuanYi Micro Hei',
            'DejaVu Sans',
            'sans-serif',
          ];

    final appliedTt =
        fontFamily.isNotEmpty &&
            !fontFamily.contains('\\') &&
            !fontFamily.contains('/')
        ? tt.apply(fontFamily: fontFamily, fontFamilyFallback: fallback)
        : tt.apply(fontFamilyFallback: fallback);

    // Dense modals have an opaque, readable background in the theme itself.
    // An overlay that owns its glass may explicitly request transparency; the
    // default must agree with the concrete Dialog / sheet Material surface.
    final modalSurface = AppDesignTokens.contentHigh(scheme.brightness);
    // 选择器确认按钮的「主题色克制着色」（与对话框主行动同源）。
    final pickerAccent = AppAccentSurface.fromScheme(scheme);
    const modalRadius = Radius.circular(28);
    final dialogShape = RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(modalRadius),
      side: BorderSide(
        color: isDark
            ? Colors.white.withAlpha(36)
            : scheme.outlineVariant.withAlpha(145),
        width: 0.8,
      ),
    );

    final inputTheme = InputDecorationTheme(
      filled: true,
      fillColor: glassControls
          ? AppControlStyle.surface(scheme, glass: true)
          : AppDesignTokens.input(scheme.brightness),
      constraints: const BoxConstraints(minHeight: minimumControl),
      hintStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
      labelStyle: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13),
      floatingLabelStyle: TextStyle(
        color: controlScheme.primary,
        fontWeight: FontWeight.w500,
      ),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        borderSide: BorderSide(color: scheme.outlineVariant, width: 1),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        borderSide: BorderSide(
          color: scheme.outlineVariant.withAlpha(160),
          width: 1,
        ),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        borderSide: BorderSide(color: controlScheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        borderSide: BorderSide(color: scheme.error, width: 1),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppDesignTokens.controlRadius),
        borderSide: BorderSide(color: scheme.error, width: 2),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      isDense: !isMobilePlatform,
    );
    final menuStyle = MenuStyle(
      backgroundColor: WidgetStatePropertyAll(menuSurface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(8),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(vertical: AppDesignTokens.spacing8),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDesignTokens.menuRadius),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
      ),
      shadowColor: WidgetStatePropertyAll(
        Colors.black.withAlpha(isDark ? 60 : 24),
      ),
      maximumSize: const WidgetStatePropertyAll(Size(320, 320)),
    );

    return ThemeData(
      useMaterial3: true,
      adaptations: const [AppSwitchThemeAdaptation()],
      colorScheme: scheme,
      // RawChip paints its state fill using Ink above a default canvas Material.
      // Keep that host transparent on glass so it cannot restore an opaque tile.
      canvasColor: glassControls
          ? Colors.transparent
          : scheme.surfaceContainerLow,
      visualDensity: VisualDensity.standard,
      materialTapTargetSize: targetSize,
      // The context-aware AppPressTheme wrapper adds reduced-motion/high-contrast
      // variants; this OS-aware base also covers isolated widgets and previews.
      splashFactory: AppPressFeedback.splashFactory,
      splashColor: AppPressFeedback.splashColor(scheme),
      highlightColor: Colors.transparent,
      hoverColor: scheme.onSurface.withValues(alpha: 0.045),
      focusColor: controlScheme.primary.withValues(alpha: 0.14),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: controlScheme.primary,
        selectionColor: controlScheme.primary.withValues(alpha: 0.22),
        selectionHandleColor: controlScheme.primary,
      ),
      // Apple 平台使用原生 Cupertino；其他平台共用横向进入与旧页视差。
      //
      // 之前用 framework 的 PredictiveBackPageTransitionsBuilder，它非手势时委托
      // FadeForwards：旧页上垫一层 ColoredBox(ColorScheme.surface)、旧页前 25% 就
      // 淡出、新页 75% 才淡入 —— 深色下前 ~112ms 只剩一块 surface 实色，就是
      // 「进入二级页先黑一下」。Zoom 更糟（scrim 是硬编码纯黑）。
      //
      // 「玻璃变黑」的另一个历史根因是快照：Zoom 默认 allowSnapshotting=true 会把
      // 进入的路由光栅化，采不到 BackdropFilter 的 backdrop。本仓库已在路由层统一
      // 关快照（smoothRoute 与各 MaterialPageRoute 都传 allowSnapshotting: false），
      // 与本次转场改动互不影响。
      pageTransitionsTheme: PageTransitionsTheme(
        builders: <TargetPlatform, PageTransitionsBuilder>{
          TargetPlatform.android: AppPageTransitionsBuilder(
            predictiveBack: predictiveBack,
          ),
          TargetPlatform.iOS: const CupertinoPageTransitionsBuilder(),
          TargetPlatform.macOS: const CupertinoPageTransitionsBuilder(),
          TargetPlatform.windows: const AppPageTransitionsBuilder(
            predictiveBack: false,
          ),
          TargetPlatform.linux: const AppPageTransitionsBuilder(
            predictiveBack: false,
          ),
        },
      ),
      fontFamilyFallback: fallback,
      textTheme: appliedTt,
      // Material controls can resolve primaryTextTheme instead of textTheme.
      primaryTextTheme: appliedTt,
      fontFamily:
          fontFamily.isNotEmpty &&
              !fontFamily.contains('/') &&
              !fontFamily.contains('\\')
          ? fontFamily
          : null,
      checkboxTheme: CheckboxThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? null
              : states.contains(WidgetState.selected)
              ? controlScheme.primary
              : Colors.transparent,
        ),
        checkColor: WidgetStatePropertyAll(controlScheme.onPrimary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
        side: BorderSide(color: scheme.outline, width: 1.5),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? scheme.onSurface.withAlpha(90)
              : states.contains(WidgetState.selected)
              ? controlScheme.primary
              : scheme.outline,
        ),
      ),
      switchTheme: appSwitchThemeFor(controlScheme),
      chipTheme: ChipThemeData(
        shape: AppControlStyle.chipShape(scheme, glass: glassControls),
        side: WidgetStateBorderSide.resolveWith(
          (states) => WidgetStateProperty.resolveAs<OutlinedBorder>(
            AppControlStyle.chipShape(scheme, glass: glassControls),
            states,
          ).side,
        ),
        color: WidgetStateProperty.resolveWith(
          (states) => AppControlStyle.surface(
            scheme,
            selected: states.contains(WidgetState.selected),
            glass: glassControls,
          ),
        ),
        // Chip resolves this style directly instead of merging TextTheme. Keep
        // the configured family, fallback glyphs and scale as well as its color.
        labelStyle: appliedTt.labelLarge?.copyWith(
          color: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.disabled)
                ? scheme.onSurface.withValues(alpha: 0.38)
                : glassControls
                ? scheme.onSurface
                : scheme.primary,
          ),
        ),
        elevation: 0,
        pressElevation: 0,
        surfaceTintColor: Colors.transparent,
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style:
            AppControlStyle.buttonStyle(
              scheme,
              outlined: true,
              glass: glassControls,
            ).copyWith(
              backgroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? AppControlStyle.surface(
                        scheme,
                        selected: true,
                        glass: glassControls,
                      )
                    : Colors.transparent,
              ),
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              ),
            ),
      ),
      listTileTheme: ListTileThemeData(
        horizontalTitleGap: 12,
        minVerticalPadding: AppDesignTokens.spacing12,
        titleTextStyle: appliedTt.bodyMedium,
        subtitleTextStyle: appliedTt.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
      ),
      scaffoldBackgroundColor: AppDesignTokens.page(scheme.brightness),
      cardTheme: CardThemeData(
        elevation: 0,
        color: AppDesignTokens.content(scheme.brightness),
        surfaceTintColor: Colors.transparent,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDesignTokens.cardRadius),
        ),
      ),
      inputDecorationTheme: inputTheme,
      // Keep action hierarchy visible: text/icons are quiet, outlined actions
      // have a single edge, and primary actions use a restrained accent face.
      textButtonTheme: TextButtonThemeData(
        style: AppControlStyle.buttonStyle(
          scheme,
          appearance: AppControlAppearance.flat,
          glass: glassControls,
        ).copyWith(minimumSize: controlSize, tapTargetSize: targetSize),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: AppControlStyle.buttonStyle(
          scheme,
          icon: true,
          appearance: AppControlAppearance.flat,
          glass: glassControls,
        ).copyWith(minimumSize: controlSize, tapTargetSize: targetSize),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: AppControlStyle.buttonStyle(scheme, glass: glassControls)
            .copyWith(
              minimumSize: controlSize,
              tapTargetSize: targetSize,
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
            ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style:
            AppControlStyle.buttonStyle(
              scheme,
              emphasized: true,
              glass: glassControls,
            ).copyWith(
              minimumSize: controlSize,
              tapTargetSize: targetSize,
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
            ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style:
            AppControlStyle.buttonStyle(
              scheme,
              outlined: true,
              glass: glassControls,
            ).copyWith(
              minimumSize: controlSize,
              tapTargetSize: targetSize,
              padding: const WidgetStatePropertyAll(
                EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              ),
            ),
      ),
      // ── 统一的滑动条 / 进度条样式 ──
      // 用户要求：所有进度条（滑动条）样式统一 —— 两边大圆角的矩形轨道、内部可滑动、
      // 滑块为主题色，并带滑动动画。
      // 放在主题层一次生效：设置页、视频滤镜/节点参数面板、任务卡等所有
      // Slider / RangeSlider 都会跟随，避免逐处替换却漏掉某处又变成两套样式。
      // 规格定义在唯一来源 widgets/app_slider.dart（轨道高 6、两端半圆、主题色滑块
      // + activationAnimation 驱动的按下放大与光晕），显式使用 AppSlider 的地方
      // 与这里完全同源，因此全应用滑动条外观一致。
      sliderTheme: appSliderThemeFor(controlScheme),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: controlScheme.primary,
        linearTrackColor: scheme.surfaceContainerHighest,
        linearMinHeight: 8,
        // 两端大圆角（高度 8 → 半径 4 = 半圆端）
        borderRadius: BorderRadius.circular(4),
        // 关掉 M3 进度条末端的实心圆点（用户要求进度条上不能出现圆）：
        // 只改 stopIndicatorColor 无效，framework 会回退到 primary；必须把半径设为 0。
        stopIndicatorRadius: 0,
        circularTrackColor: scheme.surfaceContainerHighest,
      ),
      dividerTheme: DividerThemeData(
        space: 1,
        thickness: 0.5,
        color: AppDesignTokens.separator(scheme.brightness),
      ),
      // Native menus share the same geometry, ink and readable opaque fallback
      // as transient glass menus. ThemeData cannot install a backdrop renderer.
      menuTheme: MenuThemeData(style: menuStyle),
      menuButtonTheme: MenuButtonThemeData(
        style:
            AppControlStyle.buttonStyle(
              scheme,
              appearance: AppControlAppearance.flat,
              glass: glassControls,
            ).copyWith(
              minimumSize: controlSize,
              tapTargetSize: targetSize,
              foregroundColor: WidgetStateProperty.resolveWith(
                (states) => states.contains(WidgetState.disabled)
                    ? scheme.onSurface.withValues(alpha: 0.38)
                    : scheme.onSurface,
              ),
            ),
      ),
      dropdownMenuTheme: DropdownMenuThemeData(
        inputDecorationTheme: inputTheme,
        textStyle: appliedTt.bodyMedium,
        menuStyle: menuStyle,
      ),
      // 所有弹出菜单（PopupMenuButton / 右键菜单等）统一圆角矩形。
      // 注意：PopupMenuThemeData 不支持 constraints（该参数只存在于
      // PopupMenuButton / showMenu 上），所以菜单宽度无法在主题层统一兜底。
      // 宽度上限由各 PopupMenuButton 自身的 constraints（含 maxWidth）控制，
      // 凡是显式传了 constraints 的按钮都必须带上 maxWidth，否则会覆盖掉
      // 默认的 280 上限，菜单就会按最长条目无限撑宽（见各页面注释）。
      popupMenuTheme: PopupMenuThemeData(
        color: menuSurface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppDesignTokens.menuRadius),
          side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
        ),
        elevation: 8,
      ),
      // Shared modal surfaces follow the app's rounded panels. Theme-only
      // styling preserves route focus, semantics, motion, and per-dialog sizing.
      dialogTheme: DialogThemeData(
        backgroundColor: modalSurface,
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.black.withAlpha(isDark ? 90 : 35),
        elevation: 8,
        // Shared by Material dialogs and custom modal panels.
        shape: dialogShape,
        // Explicit Dialog.constraints can opt wider for dedicated desktop editors.
        constraints: const BoxConstraints(maxWidth: 560),
        titleTextStyle: appliedTt.titleMedium?.copyWith(
          fontSize: 18,
          fontWeight: w.value < FontWeight.w600.value ? FontWeight.w600 : w,
        ),
        contentTextStyle: appliedTt.bodyMedium?.copyWith(
          color: scheme.onSurfaceVariant,
        ),
        actionsPadding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
        // A 320dp viewport still has room for the standard 280dp dialog.
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      ),
      datePickerTheme: DatePickerThemeData(
        backgroundColor: modalSurface,
        surfaceTintColor: Colors.transparent,
        shape: dialogShape,
        headerBackgroundColor: modalSurface,
        headerForegroundColor: scheme.onSurface,
        dayForegroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.onPrimary : null,
        ),
        dayBackgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.primary : null,
        ),
        todayForegroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.onPrimary : null,
        ),
        todayBackgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? scheme.primary : null,
        ),
        todayBorder: BorderSide(color: scheme.primary),
        cancelButtonStyle: TextButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHighest,
          foregroundColor: scheme.onSurfaceVariant,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        // 确认按钮与对话框主行动同一套「主题色克制着色」：
        // 不再铺满 scheme.primary（琥珀/亮黄主题下会变成无边框荧光板砖）。
        confirmButtonStyle: TextButton.styleFrom(
          backgroundColor: pickerAccent.fill,
          foregroundColor: pickerAccent.foreground,
          side: BorderSide(color: pickerAccent.border),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
      ),
      timePickerTheme: TimePickerThemeData(
        backgroundColor: modalSurface,
        shape: dialogShape,
        dialHandColor: scheme.primary,
        entryModeIconColor: scheme.primary,
        dayPeriodColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : Colors.transparent,
        ),
        dialTextColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurface,
        ),
        dayPeriodTextColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurfaceVariant,
        ),
        hourMinuteColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.surfaceContainerHighest,
        ),
        hourMinuteTextColor: WidgetStateColor.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : scheme.onSurface,
        ),
        cancelButtonStyle: TextButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHighest,
          foregroundColor: scheme.onSurfaceVariant,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
        confirmButtonStyle: TextButton.styleFrom(
          backgroundColor: pickerAccent.fill,
          foregroundColor: pickerAccent.foreground,
          side: BorderSide(color: pickerAccent.border),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        // Modal sheets inherit this color so MobileVisualTheme can replace it.
        backgroundColor: modalSurface,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: modalRadius),
        ),
        // Keep handle visibility opt-in; custom sheets already draw their own.
        dragHandleColor: scheme.onSurfaceVariant,
        dragHandleSize: const Size(36, 4),
      ),
      // 语义色（成功/警告/危险/信息/中性）：见 theme/app_semantic_colors.dart。
      // 注入到主题层后，所有 `scheme.sem.xxx` 与
      // `Theme.of(context).extension<AppSemantic>()` 都拿到同一份实例，
      // 其内部按完整 ColorScheme 做进程级缓存，主题未变时直接复用。
      extensions: <ThemeExtension<dynamic>>[
        AppSemantic.ofScheme(scheme),
        AppSurfaceTheme(effect: glassEffect, menuEffect: menuEffect),
      ],
    );
  }

  static FontWeight _fw(int w) {
    const m = {
      100: FontWeight.w100,
      200: FontWeight.w200,
      300: FontWeight.w300,
      400: FontWeight.w400,
      500: FontWeight.w500,
      600: FontWeight.w600,
      700: FontWeight.w700,
      800: FontWeight.w800,
      900: FontWeight.w900,
    };
    return m[w] ?? FontWeight.w400;
  }
}
