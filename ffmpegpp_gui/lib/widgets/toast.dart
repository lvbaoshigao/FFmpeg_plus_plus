import 'dart:async';
import 'dart:math' as math;

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show
        GlassAccessibilityData,
        GlassAccessibilityScope,
        GlassSurfaceStyle,
        InheritedGlassSurfaceStyle;
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../platform/app_platform.dart';
import '../providers/app_state.dart';
import '../services/user_message_localizer.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_semantic_colors.dart';
import '../theme/mobile_visual_theme.dart';
import 'app_card.dart';

enum ToastType { success, error, warning, info }

void showToast(
  BuildContext context,
  Object message, {
  ToastType type = ToastType.info,
}) {
  final overlay = Overlay.of(context);
  // A caller's provider or appearance overrides can live below the Navigator.
  // Capture only those scopes, not a content card's inherited solid material.
  final state = Provider.of<AppState?>(context, listen: false);
  final callerTheme = Theme.of(context);
  final overlayTheme = Theme.of(overlay.context);
  final callerMedia = MediaQuery.of(context);
  final overlayMedia = MediaQuery.of(overlay.context);
  final callerAccessibility = GlassAccessibilityData.of(context);
  final overlayAccessibility = GlassAccessibilityData.of(overlay.context);
  final mobile = isMobilePlatform;
  late OverlayEntry entry;
  var dismissed = false;
  void dismiss() {
    if (dismissed) return;
    dismissed = true;
    if (entry.mounted) entry.remove();
  }

  entry = OverlayEntry(
    builder: (ctx) {
      final currentMedia = MediaQuery.of(ctx);
      // Keep caller typography, but read viewport/safe-area/keyboard geometry
      // from the live overlay; Scaffold may already remove a caller's insets.
      final media = currentMedia.copyWith(
        textScaler: callerMedia.textScaler == overlayMedia.textScaler
            ? currentMedia.textScaler
            : callerMedia.textScaler,
        disableAnimations:
            callerMedia.disableAnimations || currentMedia.disableAnimations,
        highContrast: callerMedia.highContrast || currentMedia.highContrast,
        accessibleNavigation:
            callerMedia.accessibleNavigation ||
            currentMedia.accessibleNavigation,
      );
      final accessibility = callerAccessibility == overlayAccessibility
          ? GlassAccessibilityData.of(ctx)
          : callerAccessibility;
      return Theme(
        data: callerTheme == overlayTheme ? Theme.of(ctx) : callerTheme,
        child: MediaQuery(
          data: media,
          child: GlassAccessibilityScope(
            reduceMotion: accessibility.reduceMotion || media.disableAnimations,
            reduceTransparency:
                accessibility.reduceTransparency || media.highContrast,
            child: _ToastLanguage(
              state: state,
              builder: (ctx, language) {
                final displayMessage = UserMessageLocalizer.localize(
                  message,
                  language: language,
                );
                final scheme = Theme.of(ctx).colorScheme;
                final sem = scheme.sem;
                final (icon, color) = switch (type) {
                  ToastType.success => (
                    Icons.check_circle_rounded,
                    sem.success,
                  ),
                  ToastType.error => (Icons.cancel_rounded, sem.danger),
                  ToastType.warning => (Icons.warning_rounded, sem.warning),
                  ToastType.info => (Icons.info_rounded, sem.info),
                };
                final fontSize = mobile ? 17.0 : 13.0;
                final firstLineHeight = media.textScaler.scale(fontSize) * 1.4;
                final controlHeight = math.max(44.0, firstLineHeight + 16);
                final messagePadding = (controlHeight - firstLineHeight) / 2;
                final content = Semantics(
                  liveRegion: true,
                  container: true,
                  child: Padding(
                    padding: const EdgeInsetsDirectional.fromSTEB(16, 6, 6, 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: controlHeight,
                          child: ExcludeSemantics(
                            child: Icon(icon, size: 20, color: color),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              vertical: messagePadding,
                            ),
                            child: _ToastMessage(
                              message: displayMessage,
                              style: TextStyle(
                                fontSize: fontSize,
                                height: 1.4,
                                color: scheme.onSurface,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        IconButton(
                          key: const ValueKey('app-toast-dismiss'),
                          tooltip: language == 'zh' ? '关闭' : 'Close',
                          constraints: BoxConstraints(
                            minWidth: 44,
                            minHeight: controlHeight,
                          ),
                          onPressed: dismiss,
                          icon: Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                final Widget surface = state == null
                    // Provider-free hosts have no saved card preference to resolve.
                    ? Card(
                        key: const ValueKey('app-toast-surface'),
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(
                            MobileVisualTheme.of(ctx)
                                .cardRadius(AppDesignTokens.cardRadius),
                          ),
                        ),
                        child: content,
                      )
                    : InheritedGlassSurfaceStyle(
                        surfaceStyle: GlassSurfaceStyle.glass,
                        child: AppCard(
                          key: const ValueKey('app-toast-surface'),
                          style: state.config.cardStyle,
                          padding: EdgeInsets.zero,
                          child: content,
                        ),
                      );
                return Positioned.fill(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      double safe(
                        double padding,
                        double viewPadding,
                        double inset,
                      ) => math.max(padding, math.max(viewPadding, inset));
                      final top = safe(
                        media.padding.top,
                        media.viewPadding.top,
                        media.viewInsets.top,
                      );
                      final bottom = safe(
                        media.padding.bottom,
                        media.viewPadding.bottom,
                        media.viewInsets.bottom,
                      );
                      final available = math.max(
                        0.0,
                        constraints.maxHeight - top - bottom,
                      );
                      final topGap = math.min(
                        mobile ? 8.0 : 48.0,
                        math.max(0.0, available - 64),
                      );
                      // Keep room for the close target, padding and material rim.
                      // Decorative spacing yields first when the keyboard is tall.
                      final bottomGap = math.min(
                        16.0,
                        math.max(0.0, available - topGap - 64),
                      );
                      return Padding(
                        padding: EdgeInsets.fromLTRB(
                          safe(
                                media.padding.left,
                                media.viewPadding.left,
                                media.viewInsets.left,
                              ) +
                              16,
                          top + topGap,
                          safe(
                                media.padding.right,
                                media.viewPadding.right,
                                media.viewInsets.right,
                              ) +
                              16,
                          bottom + bottomGap,
                        ),
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 420),
                            child: _ToastMotion(
                              onDismiss: dismiss,
                              duration: Duration(
                                seconds: displayMessage.runes.length > 60
                                    ? (displayMessage.runes.length /
                                              (language == 'zh' ? 6 : 12))
                                          .ceil()
                                          .clamp(6, 180)
                                    : 4,
                              ),
                              child: surface,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
  overlay.insert(entry);
}

/// Only text scrolls. The close action and material stay fixed in the viewport.
class _ToastMessage extends StatefulWidget {
  const _ToastMessage({required this.message, required this.style});
  final String message;
  final TextStyle style;

  @override
  State<_ToastMessage> createState() => _ToastMessageState();
}

class _ToastMessageState extends State<_ToastMessage> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ScrollConfiguration(
    behavior: ScrollConfiguration.of(context).copyWith(scrollbars: false),
    child: Scrollbar(
      controller: _scroll,
      thumbVisibility: true,
      interactive: true,
      child: SingleChildScrollView(
        key: const ValueKey('app-toast-scroll'),
        controller: _scroll,
        primary: false,
        padding: const EdgeInsets.only(right: 8),
        child: DefaultTextStyle(
          // Do not inherit a trigger button's line cap or ellipsis.
          style: DefaultTextStyle.of(context).style,
          softWrap: true,
          overflow: TextOverflow.visible,
          child: Text(
            widget.message,
            key: const ValueKey('app-toast-message'),
            style: widget.style,
            softWrap: true,
            overflow: TextOverflow.visible,
          ),
        ),
      ),
    ),
  );
}

/// Watches and bridges the captured provider into the separate overlay subtree.
class _ToastLanguage extends StatelessWidget {
  const _ToastLanguage({required this.state, required this.builder});
  final AppState? state;
  final Widget Function(BuildContext context, String language) builder;

  @override
  Widget build(BuildContext context) {
    final state = this.state;
    if (state == null) {
      return builder(context, Localizations.localeOf(context).languageCode);
    }
    return ChangeNotifierProvider<AppState>.value(
      value: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => builder(context, state.config.language),
      ),
    );
  }
}

/// Own the ticker and timeout in the overlay subtree so preference changes and
/// navigator teardown stop motion immediately, including desktop toasts.
class _ToastMotion extends StatefulWidget {
  const _ToastMotion({
    required this.onDismiss,
    required this.duration,
    required this.child,
  });

  final VoidCallback onDismiss;
  final Duration duration;
  final Widget child;

  @override
  State<_ToastMotion> createState() => _ToastMotionState();
}

class _ToastMotionState extends State<_ToastMotion>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final CurvedAnimation _animation;
  Timer? _timeout;
  bool _reduceMotion = false;
  bool _started = false;
  bool _closing = false;
  bool _accessibleNavigation = false;
  bool _hovered = false;
  bool _focused = false;
  bool _scrolling = false;

  void _pauseTimeout() {
    _timeout?.cancel();
    _timeout = null;
  }

  void _resumeTimeout() {
    if (!mounted ||
        _closing ||
        _accessibleNavigation ||
        _hovered ||
        _focused ||
        _scrolling) {
      return;
    }
    _timeout ??= Timer(widget.duration, _close);
  }

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    _animation = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOut,
      reverseCurve: Curves.easeIn,
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion =
        MediaQuery.disableAnimationsOf(context) ||
        GlassAccessibilityData.of(context).reduceMotion;
    // Screen-reader users dismiss explicitly, so an announcement cannot vanish
    // before they finish reading it. The close button remains keyboard reachable.
    _accessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    if (_accessibleNavigation) {
      _pauseTimeout();
    } else {
      _resumeTimeout();
    }
    if (_reduceMotion) {
      _controller.value = _closing ? 0 : 1;
      if (_closing) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onDismiss();
        });
      }
    } else if (!_started) {
      _controller.forward();
    }
    _started = true;
  }

  void _close() {
    if (!mounted) return;
    _closing = true;
    if (_reduceMotion) {
      widget.onDismiss();
    } else {
      _controller.reverse().whenComplete(() {
        if (mounted) widget.onDismiss();
      });
    }
  }

  @override
  void dispose() {
    _timeout?.cancel();
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Keep glass sampling live: translate at most four pixels, without opacity.
    final content = _reduceMotion
        ? widget.child
        : AnimatedBuilder(
            animation: _animation,
            child: widget.child,
            builder: (context, child) => Transform.translate(
              offset: Offset(0, -4 * (1 - _animation.value)),
              child: child,
            ),
          );
    return Focus(
      canRequestFocus: false,
      onFocusChange: (focused) {
        _focused = focused;
        focused ? _pauseTimeout() : _resumeTimeout();
      },
      child: MouseRegion(
        onEnter: (_) {
          _hovered = true;
          _pauseTimeout();
        },
        onExit: (_) {
          _hovered = false;
          _resumeTimeout();
        },
        child: NotificationListener<ScrollNotification>(
          onNotification: (notification) {
            if (notification is ScrollStartNotification) {
              _scrolling = true;
              _pauseTimeout();
            } else if (notification is ScrollEndNotification) {
              _scrolling = false;
              _resumeTimeout();
            }
            return false;
          },
          child: content,
        ),
      ),
    );
  }
}
