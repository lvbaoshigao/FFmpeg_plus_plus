import 'dart:async';

import 'package:liquid_glass_widgets/liquid_glass_widgets.dart'
    show GlassAccessibilityData;
import 'package:material_ui/material_ui.dart';

import '../platform/app_platform.dart';
import '../theme/app_semantic_colors.dart';
import 'liquid_glass_fallback.dart'
    show cachedGlassBlur, mobileGlassEffectsReducedOf, mobileGlassSigma;

enum ToastType { success, error, warning, info }

void showToast(
  BuildContext context,
  String message, {
  ToastType type = ToastType.info,
}) {
  final overlay = Overlay.of(context);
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
      final scheme = Theme.of(ctx).colorScheme;
      final media = MediaQuery.of(ctx);
      final highContrast = media.highContrast;
      final accessibility = GlassAccessibilityData.of(ctx);
      final radius = BorderRadius.circular(20);
      final effectsReduced =
          mobileGlassEffectsReducedOf(ctx) ||
          accessibility.reduceMotion ||
          accessibility.reduceTransparency ||
          highContrast;
      final sigma = mobile ? mobileGlassSigma(8) : 8.0;
      final top = mobile ? media.padding.top + 8 : media.padding.top + 48;
      final sem = scheme.sem;
      final (icon, color) = switch (type) {
        ToastType.success => (Icons.check_circle_rounded, sem.success),
        ToastType.error => (Icons.cancel_rounded, sem.danger),
        ToastType.warning => (Icons.warning_rounded, sem.warning),
        ToastType.info => (Icons.info_rounded, sem.info),
      };

      Widget surface = Container(
        key: const ValueKey('app-toast-surface'),
        padding: const EdgeInsets.fromLTRB(16, 8, 6, 8),
        decoration: BoxDecoration(
          borderRadius: radius,
          color: scheme.surfaceContainerHigh.withAlpha(
            effectsReduced ? 255 : 242,
          ),
          border: Border.all(
            color: highContrast ? scheme.onSurface : scheme.outlineVariant,
            width: highContrast ? 1.5 : 0.7,
          ),
        ),
        child: Semantics(
          liveRegion: true,
          container: true,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  message,
                  key: const ValueKey('app-toast-message'),
                  style: TextStyle(
                    fontSize: mobile ? 17 : 13,
                    color: scheme.onSurface,
                    fontWeight: FontWeight.w500,
                  ),
                  softWrap: true,
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('app-toast-dismiss'),
                tooltip: MaterialLocalizations.of(ctx).closeButtonTooltip,
                constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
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
      surface = ClipRRect(
        borderRadius: radius,
        child: effectsReduced || sigma <= 0
            ? surface
            : BackdropFilter(
                filter: cachedGlassBlur(sigma),
                // 淡入淡出的离屏图层使用 src，避免背景被重复混合。
                blendMode: BlendMode.src,
                child: surface,
              ),
      );
      final toast = Material(
        color: Colors.transparent,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: 420,
            maxHeight:
                (media.size.height -
                        top -
                        media.viewInsets.bottom -
                        media.padding.bottom -
                        16)
                    .clamp(0.0, double.infinity),
          ),
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withAlpha(30),
                blurRadius: 20,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: SingleChildScrollView(child: surface),
        ),
      );
      return Positioned(
        top: top,
        left: media.padding.left + 16,
        right: media.padding.right + 16,
        child: Center(
          child: _ToastMotion(
            onDismiss: dismiss,
            duration: Duration(seconds: message.runes.length > 60 ? 6 : 4),
            child: toast,
          ),
        ),
      );
    },
  );

  overlay.insert(entry);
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
    if (MediaQuery.accessibleNavigationOf(context)) {
      _timeout?.cancel();
      _timeout = null;
    } else if (!_closing) {
      _timeout ??= Timer(widget.duration, _close);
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
    if (_reduceMotion) return widget.child;
    return FadeTransition(
      opacity: _animation,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, -0.3),
          end: Offset.zero,
        ).animate(_animation),
        child: widget.child,
      ),
    );
  }
}
