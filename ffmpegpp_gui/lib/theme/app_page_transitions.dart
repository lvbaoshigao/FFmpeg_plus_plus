import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Android page motion without page opacity, scrims, snapshots, or filters.
///
/// The primary and secondary routes share one stable transform/clip tree during
/// push, drag, cancel, and pop. Changing the wrapper types reparents the route's
/// cached GlobalKey subtree and rebuilds its inherited-widget dependents.
class AppPageTransitionsBuilder extends PageTransitionsBuilder {
  const AppPageTransitionsBuilder({this.predictiveBack = true});

  /// Whether Android's predictive back events are handled by this transition.
  final bool predictiveBack;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 280);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 240);

  // A new level enters from the trailing edge; its parent remains spatially
  // connected underneath, matching the navigation hierarchy on Apple platforms.
  static const double _enterFraction = 1.0;
  static const double _exitFraction = 1.0 / 3.0;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    Widget content(_BackGesture? gesture) => _AppPageTransition(
      animation: animation,
      secondaryAnimation: secondaryAnimation,
      gesture: gesture,
      child: child,
    );
    return _PredictiveBackDetector(
      route: route,
      enabled:
          predictiveBack &&
          Theme.of(context).platform == TargetPlatform.android,
      builder: content,
    );
  }
}

@immutable
class _BackGesture {
  const _BackGesture({required this.direction, this.commitFrom});

  /// Physical swipe edge, independent of the reading direction.
  final double direction;

  /// The drag progress captured at commit; null while dragging/cancelling.
  final double? commitFrom;
}

class _AppPageTransition extends StatefulWidget {
  const _AppPageTransition({
    required this.animation,
    required this.secondaryAnimation,
    required this.gesture,
    required this.child,
  });

  final Animation<double> animation;
  final Animation<double> secondaryAnimation;
  final _BackGesture? gesture;
  final Widget child;

  @override
  State<_AppPageTransition> createState() => _AppPageTransitionState();
}

class _AppPageTransitionState extends State<_AppPageTransition> {
  late Listenable _animations;

  @override
  void initState() {
    super.initState();
    _updateAnimations();
  }

  void _updateAnimations() {
    _animations = Listenable.merge([
      widget.animation,
      widget.secondaryAnimation,
    ]);
  }

  @override
  void didUpdateWidget(_AppPageTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.animation != oldWidget.animation ||
        widget.secondaryAnimation != oldWidget.secondaryAnimation) {
      _updateAnimations();
    }
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.widthOf(context);
    final disabled = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context) == TextDirection.rtl
        ? -1.0
        : 1.0;
    return AnimatedBuilder(
      animation: _animations,
      child: widget.child,
      builder: (context, child) {
        final progress = appEnterFactor(widget.animation);
        // Evaluate one reversible curve from the value, never the status. The
        // predictive card below deliberately keeps using the raw drag progress.
        final enter = 1.0 - _appNavigationFactor(widget.animation);
        final exit =
            -direction *
            AppPageTransitionsBuilder._exitFraction *
            // A predictive card reveals every edge of its parent. Moving that
            // parent exposes the Navigator host (and shifts live glass sampling)
            // along the opposite edge. Keep it full-bleed until drag, cancel, or
            // commit has ended; ordinary push/pop retain their parallax.
            (Navigator.of(context).userGestureInProgress
                ? 0.0
                : _appNavigationFactor(widget.secondaryAnimation)) *
            width;
        var dx =
            direction *
                AppPageTransitionsBuilder._enterFraction *
                enter *
                width +
            exit;
        var scale = 1.0;
        var radius = 0.0;
        final gesture = widget.gesture;
        if (gesture != null) {
          final from = gesture.commitFrom;
          final shrink = Curves.easeOutCubic.transform(
            (from ?? progress).clamp(0.0, 1.0),
          );
          final start = gesture.direction * 0.08 * width * shrink;
          dx = start + exit;
          if (from != null) {
            final remaining = 1.0 - from;
            final t = remaining > 0.0
                ? ((progress - from) / remaining).clamp(0.0, 1.0)
                : 0.0;
            dx +=
                (gesture.direction * width - start) *
                Curves.easeIn.transform(t);
          }
          scale = 1.0 - 0.10 * shrink;
          radius = 36.0 * (shrink / 0.12).clamp(0.0, 1.0);
        }
        if (disabled) {
          dx = 0.0;
          scale = 1.0;
          radius = 0.0;
        }
        // Keep both render objects mounted even at identity/zero radius. No
        // antiAliasWithSaveLayer, Opacity, or additional backdrop sampling.
        return Transform(
          alignment: Alignment.center,
          transform: Matrix4.identity()
            ..translateByDouble(dx, 0.0, 0.0, 1.0)
            ..scaleByDouble(scale, scale, 1.0, 1.0),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(radius),
            clipBehavior: radius > 0.0 ? Clip.antiAlias : Clip.none,
            child: child,
          ),
        );
      },
    );
  }
}

/// A live, platform-adaptive page route without raster snapshots.
///
/// Keep Material's platform dispatch: iOS/macOS use the configured Cupertino
/// transition, including its edge-back recognizer and the SDK's timing.
class AppPageRoute<T> extends MaterialPageRoute<T> {
  AppPageRoute({required super.builder}) : super(allowSnapshotting: false);

  bool get _disableAnimations {
    final context = navigator?.context;
    return context != null && MediaQuery.disableAnimationsOf(context);
  }

  @override
  Duration get transitionDuration =>
      _disableAnimations ? Duration.zero : super.transitionDuration;

  @override
  Duration get reverseTransitionDuration =>
      _disableAnimations ? Duration.zero : super.reverseTransitionDuration;
}

/// Linear entrance displacement, shared by push, drag, cancel, and pop.
/// Mapping only the value avoids jumps when the animation changes direction.
double appEnterFactor(Animation<double> animation) =>
    1.0 - animation.value.clamp(0.0, 1.0);

/// Shared spatial timing for ordinary navigation and its outgoing parallax.
/// A symmetric value-only curve stays continuous when navigation reverses.
double _appNavigationFactor(Animation<double> animation) =>
    Curves.easeInOutCubic.transform(animation.value.clamp(0.0, 1.0));

/// Shared slide primitive for callers with their own transitionsBuilder.
/// Honors RTL and reduced motion, keeping the child mounted even at rest.
class AppSlideInTransition extends StatelessWidget {
  const AppSlideInTransition({
    super.key,
    required this.animation,
    required this.child,
    this.fraction = 0.06,
  });

  final Animation<double> animation;
  final Widget child;
  final double fraction;

  @override
  Widget build(BuildContext context) {
    final disabled = MediaQuery.disableAnimationsOf(context);
    final direction = Directionality.of(context) == TextDirection.rtl
        ? -1.0
        : 1.0;
    final distance = direction * fraction * MediaQuery.widthOf(context);
    return AnimatedBuilder(
      animation: animation,
      child: child,
      builder: (context, child) => Transform.translate(
        offset: Offset(
          disabled ? 0.0 : appEnterFactor(animation) * distance,
          0.0,
        ),
        child: child,
      ),
    );
  }
}

/// 预测式返回手势观察者。
///
/// 只做一件事：把手势事件转交给路由（framework 收到 `route.animation` 的推进后，
/// [AppPageTransitionsBuilder] 的位移会自然跟随手指）。判定用
/// `route.isCurrent && route.popGestureEnabled` —— 后者在 `PopScope(canPop: false)`
/// 的页面上是 false（编辑器页就是），此时不能吞掉手势。
class _PredictiveBackDetector extends StatefulWidget {
  const _PredictiveBackDetector({
    required this.route,
    required this.enabled,
    required this.builder,
  });

  final PageRoute<dynamic> route;
  final bool enabled;
  final Widget Function(_BackGesture? gesture) builder;

  @override
  State<_PredictiveBackDetector> createState() =>
      _PredictiveBackDetectorState();
}

class _PredictiveBackDetectorState extends State<_PredictiveBackDetector>
    with WidgetsBindingObserver {
  bool _active = false;
  bool _receiving = false;
  double _direction = 1;
  double? _commitFrom;
  NavigatorState? _navigator;
  Animation<double>? _commitAnimation;

  bool get _canStart =>
      widget.enabled &&
      !_active &&
      _navigator?.userGestureInProgress != true &&
      widget.route.isCurrent &&
      widget.route.popGestureEnabled;

  void _gestureChanged() {
    if (_navigator?.userGestureInProgress == true || !mounted || !_active) {
      return;
    }
    _navigator?.userGestureInProgressNotifier.removeListener(_gestureChanged);
    _navigator = null;
    _commitAnimation?.removeStatusListener(_stopCommittedGesture);
    _commitAnimation = null;
    setState(() {
      _active = false;
      _receiving = false;
      _commitFrom = null;
    });
  }

  void _stopCommittedGesture(AnimationStatus status) {
    if (status != AnimationStatus.dismissed &&
        status != AnimationStatus.completed) {
      return;
    }
    // A zero-duration pop can finish synchronously inside Navigator.pop. Its
    // status listener and the caller's fallback must release ownership once.
    final animation = _commitAnimation;
    if (animation == null) return;
    animation.removeStatusListener(_stopCommittedGesture);
    _commitAnimation = null;
    _navigator?.didStopUserGesture();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didUpdateWidget(_PredictiveBackDetector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _receiving) {
      // Theme changes happen during build. Defer route/notifier mutations until
      // the tree is unlocked, retaining the card until cancellation completes.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !widget.enabled && _receiving) handleCancelBackGesture();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _commitAnimation?.removeStatusListener(_stopCommittedGesture);
    // A route removed mid-gesture (drag, commit, or the cancel animation) must
    // not leave the Navigator stuck in user-gesture mode: the framework only
    // releases ownership from an animation-status listener that never fires
    // when the route is disposed while still animating. Drop our own
    // notifier listener first — didStopUserGesture notifies synchronously
    // and would otherwise call setState while the tree is locked.
    final navigator = _navigator;
    if (navigator != null) {
      navigator.userGestureInProgressNotifier.removeListener(_gestureChanged);
      // A live route owns the framework cancellation listener until its
      // forward animation finishes, even if this detector is removed by a
      // theme change. Only take over that cleanup if the route was removed.
      final frameworkCancelling =
          !_receiving && _commitAnimation == null && widget.route.isActive;
      if (_active && !frameworkCancelling && navigator.userGestureInProgress) {
        // Navigator also notifies widgets outside this route. Defer until the
        // tree is unlocked, rather than triggering their rebuilds in dispose.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (navigator.mounted && navigator.userGestureInProgress) {
            navigator.didStopUserGesture();
          }
        });
      }
      _navigator = null;
    }
    super.dispose();
  }

  @override
  bool handleStartBackGesture(PredictiveBackEvent backEvent) {
    // 实体返回键（isButtonEvent）不是手势，交给系统默认路径处理。
    if (backEvent.isButtonEvent || !_canStart) return false;
    if (_navigator != widget.route.navigator) {
      _navigator?.userGestureInProgressNotifier.removeListener(_gestureChanged);
      _navigator = widget.route.navigator;
      _navigator?.userGestureInProgressNotifier.addListener(_gestureChanged);
    }
    setState(() {
      _active = _receiving = true;
      _commitFrom = null;
      _direction = backEvent.swipeEdge == SwipeEdge.left ? 1 : -1;
    });
    widget.route.handleStartBackGesture(progress: 1 - backEvent.progress);
    return true;
  }

  @override
  void handleUpdateBackGestureProgress(PredictiveBackEvent backEvent) {
    if (!_receiving) return;
    widget.route.handleUpdateBackGestureProgress(
      progress: 1 - backEvent.progress,
    );
  }

  @override
  void handleCancelBackGesture() {
    if (!_receiving) return;
    _receiving = false;
    widget.route.handleCancelBackGesture();
  }

  @override
  void handleCommitBackGesture() {
    if (!_receiving) return;
    // 记下松手时的进度：卡片从这里继续滑出屏幕，而不是跳回整页平移。
    setState(() {
      _receiving = false;
      _commitFrom = (1.0 - (widget.route.animation?.value ?? 1.0)).clamp(
        0.0,
        1.0,
      );
    });
    // Flutter 3.50's handleCommitBackGesture restarts reverse from upperBound.
    // Pop already reverses from the drag value, so keep that continuous animation.
    _commitAnimation = widget.route.animation;
    _commitAnimation?.addStatusListener(_stopCommittedGesture);
    if (widget.route.isCurrent) _navigator?.pop();
    if (_commitAnimation?.isAnimating != true) {
      _stopCommittedGesture(AnimationStatus.dismissed);
    }
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    _active
        ? _BackGesture(direction: _direction, commitFrom: _commitFrom)
        : null,
  );
}
