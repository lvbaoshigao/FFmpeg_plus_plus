import 'package:material_ui/material_ui.dart';

/// Shared material vocabulary for cards, panels, floating navigation and menus.
/// Dense input wells may opt out; accessibility can require an opaque fallback.
@immutable
class AppSurfaceTheme extends ThemeExtension<AppSurfaceTheme> {
  const AppSurfaceTheme({this.effect = 'none'});

  final String effect;

  static String normalize(String value) => switch (value) {
    'liquid' => 'liquid',
    'blur' || 'frosted' => 'blur',
    'gray' => 'gray',
    _ => 'theme',
  };

  String get style => normalize(effect);

  String get menuAppearance => switch (style) {
    'blur' => 'frosted',
    final value => value,
  };

  static AppSurfaceTheme of(BuildContext context) =>
      Theme.of(context).extension<AppSurfaceTheme>() ?? const AppSurfaceTheme();

  @override
  AppSurfaceTheme copyWith({String? effect}) =>
      AppSurfaceTheme(effect: effect ?? this.effect);

  // Material changes are discrete. Cross-fading through a half-glass state
  // remounts input surfaces and briefly loses their contrast.
  @override
  AppSurfaceTheme lerp(covariant AppSurfaceTheme? other, double t) =>
      other == null || t < 0.5 ? this : other;
}
