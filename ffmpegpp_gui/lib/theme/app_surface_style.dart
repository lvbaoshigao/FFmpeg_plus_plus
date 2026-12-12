import 'package:material_ui/material_ui.dart';

import '../models/models.dart';

/// Card material tokens do not depend on the navigation/control preset.
extension CardMaterialSurface on CardMaterial {
  String get surfaceStyle => switch (this) {
    CardMaterial.liquidGlass || CardMaterial.transparentLiquidGlass => 'liquid',
    CardMaterial.frosted => 'blur',
    CardMaterial.solid => 'theme',
  };

  bool get isClear => this == CardMaterial.transparentLiquidGlass;
  bool get isLiquid => surfaceStyle == 'liquid';
  // Glass gets its colour from the backdrop; only solid cards carry the accent.
  bool get followsTheme => this == CardMaterial.solid;

  /// Gloss stays below the desktop/mobile caps so it preserves backdrop detail;
  /// frost diffuses it. The wallpaper cache uses these same logical sigmas.
  double get blurSigma => switch (this) {
    CardMaterial.transparentLiquidGlass => 2,
    CardMaterial.liquidGlass => 4,
    CardMaterial.frosted => 20,
    CardMaterial.solid => 0,
  };
}

/// Shared material vocabulary for cards, panels, floating navigation and menus.
/// Dense input wells may opt out; accessibility can require an opaque fallback.
@immutable
class AppSurfaceTheme extends ThemeExtension<AppSurfaceTheme> {
  const AppSurfaceTheme({this.effect = 'none', this.menuEffect});

  final String effect;

  /// Transient menus use the independent card-material preference.
  final String? menuEffect;

  static String normalize(String value) => switch (value) {
    'liquid' => 'liquid',
    'blur' || 'frosted' => 'blur',
    'gray' => 'gray',
    _ => 'theme',
  };

  String get style => normalize(effect);

  bool get isTranslucent => style == 'liquid' || style == 'blur';

  String get menuAppearance => switch (normalize(menuEffect ?? effect)) {
    'blur' => 'frosted',
    final value => value,
  };

  static AppSurfaceTheme of(BuildContext context) =>
      Theme.of(context).extension<AppSurfaceTheme>() ?? const AppSurfaceTheme();

  @override
  AppSurfaceTheme copyWith({String? effect, String? menuEffect}) =>
      AppSurfaceTheme(
        effect: effect ?? this.effect,
        menuEffect: menuEffect ?? this.menuEffect,
      );

  // Material changes are discrete. Cross-fading through a half-glass state
  // remounts input surfaces and briefly loses their contrast.
  @override
  AppSurfaceTheme lerp(covariant AppSurfaceTheme? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
