import 'package:cupertino_ui/cupertino_ui.dart'
    show CupertinoPageTransitionsBuilder;
import 'package:material_ui/material_ui.dart';

import 'app_motion_binding.dart';
import 'app_page_transitions.dart';

/// Applies the app preference together with the platform accessibility setting.
/// Keep the Navigator and its overlays below this scope in every window.
class AppMotion extends StatelessWidget {
  const AppMotion({super.key, required this.disabled, required this.child});

  final bool disabled;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final binding = WidgetsBinding.instance;
    if (binding is AppMotionBinding) {
      binding.appAnimationsDisabled = disabled;
    }
    final media = MediaQuery.of(context);
    final reduceMotion = disabled || media.disableAnimations;
    final theme = Theme.of(context);
    return MediaQuery(
      data: media.copyWith(
        disableAnimations: reduceMotion,
        accessibleNavigation: media.accessibleNavigation || reduceMotion,
      ),
      child: Theme(
        data: reduceMotion
            ? theme.copyWith(
                pageTransitionsTheme: PageTransitionsTheme(
                  builders: {
                    for (final platform in TargetPlatform.values)
                      platform: _NoMotionPageTransitionsBuilder(
                        theme.pageTransitionsTheme.builders[platform] ??
                            switch (platform) {
                              TargetPlatform.iOS || TargetPlatform.macOS =>
                                const CupertinoPageTransitionsBuilder(),
                              _ => const AppPageTransitionsBuilder(
                                predictiveBack: false,
                              ),
                            },
                      ),
                  },
                ),
                expansionTileTheme: theme.expansionTileTheme.copyWith(
                  expansionAnimationStyle: AnimationStyle.noAnimation,
                ),
                textButtonTheme: TextButtonThemeData(
                  style: (theme.textButtonTheme.style ?? const ButtonStyle())
                      .copyWith(animationDuration: Duration.zero),
                ),
                elevatedButtonTheme: ElevatedButtonThemeData(
                  style:
                      (theme.elevatedButtonTheme.style ?? const ButtonStyle())
                          .copyWith(animationDuration: Duration.zero),
                ),
                filledButtonTheme: FilledButtonThemeData(
                  style: (theme.filledButtonTheme.style ?? const ButtonStyle())
                      .copyWith(animationDuration: Duration.zero),
                ),
                outlinedButtonTheme: OutlinedButtonThemeData(
                  style:
                      (theme.outlinedButtonTheme.style ?? const ButtonStyle())
                          .copyWith(animationDuration: Duration.zero),
                ),
                iconButtonTheme: IconButtonThemeData(
                  style: (theme.iconButtonTheme.style ?? const ButtonStyle())
                      .copyWith(animationDuration: Duration.zero),
                ),
              )
            : theme,
        child: child,
      ),
    );
  }
}

// Keep each platform's navigation machinery mounted, including Cupertino's
// edge recognizer and Android's predictive-back observer. Only the visual
// animations are pinned to rest; the route's real controller still receives
// gestures and drives navigation, cancellation, and ownership cleanup.
class _NoMotionPageTransitionsBuilder extends PageTransitionsBuilder {
  const _NoMotionPageTransitionsBuilder(this.original);

  final PageTransitionsBuilder original;

  @override
  Duration get transitionDuration => Duration.zero;

  @override
  Duration get reverseTransitionDuration => Duration.zero;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => original.buildTransitions(
    route,
    context,
    kAlwaysCompleteAnimation,
    kAlwaysDismissedAnimation,
    child,
  );
}
