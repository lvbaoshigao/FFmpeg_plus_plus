import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../providers/app_state.dart';
import '../theme/app_design_tokens.dart';
import '../theme/app_interaction_motion.dart';
import '../theme/app_strings.dart';
import '../theme/app_surface_style.dart';
import 'app_alert_dialog.dart';
import 'app_card.dart';
import 'payment_model/payment_glb.dart';
import 'payment_model/payment_model_painter.dart';

Future<void> showPaymentModelDialog(
  BuildContext context, {
  PaymentModelLoader? modelLoader,
}) => showDialog<void>(
  context: context,
  animationStyle: MediaQuery.disableAnimationsOf(context)
      ? AnimationStyle.noAnimation
      : null,
  builder: (_) => _PaymentModelDialog(modelLoader: modelLoader),
);

class _PaymentModelDialog extends StatefulWidget {
  const _PaymentModelDialog({this.modelLoader});

  final PaymentModelLoader? modelLoader;

  @override
  State<_PaymentModelDialog> createState() => _PaymentModelDialogState();
}

class _PaymentModelDialogState extends State<_PaymentModelDialog> {
  // AppCard changes its renderer subtree when the material changes. Reparent
  // the existing viewer so its loaded images, selected face and focus survive.
  final _viewerKey = GlobalKey();
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final language = context.select<AppState, String>(
      (state) => state.config.language,
    );
    final strings = AppStrings.of(language);
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, bounds) {
        final availableHeight =
            bounds.maxHeight - MediaQuery.viewInsetsOf(context).vertical;
        final compact =
            bounds.maxWidth < 600 ||
            availableHeight < 600 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        return Dialog(
          key: const ValueKey('payment_model_dialog'),
          constraints: const BoxConstraints(maxWidth: 680),
          insetPadding: const EdgeInsets.all(AppDesignTokens.spacing16),
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          child: AppCard(
            key: const ValueKey('payment_dialog_surface'),
            style: AppSurfaceTheme.of(context).style,
            padding: EdgeInsets.all(
              compact ? AppDesignTokens.spacing16 : AppDesignTokens.spacing24,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  namesRoute: true,
                  header: true,
                  child: Text(
                    strings.aboutSponsor,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(height: AppDesignTokens.spacing16),
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, contentBounds) => Scrollbar(
                      controller: _scroll,
                      child: SingleChildScrollView(
                        key: const ValueKey('payment_dialog_scroll'),
                        controller: _scroll,
                        padding: const EdgeInsetsDirectional.only(end: 4),
                        child: PaymentModelViewer(
                          key: _viewerKey,
                          strings: strings,
                          modelLoader: widget.modelLoader,
                          compact: compact,
                          maxViewportHeight: contentBounds.maxHeight * .75,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppDesignTokens.spacing8),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: TextButton(
                    key: const ValueKey('payment_dialog_close'),
                    style: AppDialogAction.styleOf(
                      context,
                      AppDialogActionRole.cancel,
                    ),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(strings.aboutClose),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

typedef PaymentModelLoader = Future<PaymentModel> Function(
  AssetBundle bundle,
  String asset,
);

Future<PaymentModel> _loadPaymentModel(
  AssetBundle bundle,
  String asset,
) async => PaymentModel.load(await bundle.load(asset));

typedef _View = ({double yaw, double pitch, double zoom});

/// A local GLB viewer using Flutter's own raster pipeline, with no platform view
/// or browser. Only interaction and finite face transitions schedule frames.
class PaymentModelViewer extends StatefulWidget {
  const PaymentModelViewer({
    super.key,
    required this.strings,
    this.asset = 'assets/models/payment-qr.glb',
    this.imagePrefix = 'rele/',
    this.modelLoader,
    this.compact = false,
    this.maxViewportHeight = 420,
  });

  final AppStrings strings;
  final String asset;
  final String imagePrefix;

  /// Short hosts can choose a scroll-friendly static QR by default.
  final bool compact;
  final double maxViewportHeight;

  /// A loader override for hosts with their own asset bundle and deterministic tests.
  final PaymentModelLoader? modelLoader;

  @override
  State<PaymentModelViewer> createState() => _PaymentModelViewerState();
}

class _PaymentModelViewerState extends State<PaymentModelViewer>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  static const _initial = (yaw: 0.28, pitch: -0.08, zoom: 1.0);
  static const _minZoom = 0.65;
  static const _maxZoom = 2.0;
  final _view = ValueNotifier<_View>(_initial);
  final _focus = FocusNode();
  final _imageTransform = TransformationController();
  bool _showFocus = false;
  bool get _imageMode => (_original ?? _compactLayout) || _failed;
  late final AnimationController _turn;
  _View _from = _initial;
  _View _target = _initial;
  _View _gestureStart = _initial;
  Offset _gestureOrigin = Offset.zero;
  PaymentModel? _model;
  bool _started = false;
  bool _failed = false;
  bool? _original;
  bool _compactLayout = false;
  bool _wechat = true;

  String get _faceLabel =>
      _wechat ? widget.strings.aboutWxTitle : widget.strings.aboutZfbTitle;
  String get _image => '${widget.imagePrefix}${_wechat ? 'wx.png' : 'zfb.jpg'}';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _turn =
        AnimationController(
          vsync: this,
          duration: AppInteractionMotion.stateDuration * 2,
        )..addListener(() {
          final t = Curves.easeInOutCubic.transform(_turn.value);
          _view.value = (
            yaw: _from.yaw + (_target.yaw - _from.yaw) * t,
            pitch: _from.pitch + (_target.pitch - _from.pitch) * t,
            zoom: _from.zoom + (_target.zoom - _from.zoom) * t,
          );
        });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_started) {
      _started = true;
      _load(DefaultAssetBundle.of(context));
    }
    if (MediaQuery.disableAnimationsOf(context) && _turn.isAnimating) {
      _turn.stop();
      _view.value = _target;
    }
    if (!TickerMode.valuesOf(context).enabled) _finishTurn();
  }

  Future<void> _load(AssetBundle bundle) async {
    try {
      final model = await (widget.modelLoader ?? _loadPaymentModel)(
        bundle,
        widget.asset,
      );
      if (!mounted) {
        model.dispose();
        return;
      }
      setState(() => _model = model);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  void _finishTurn() {
    if (!_turn.isAnimating) return;
    _turn.stop();
    _view.value = _target;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _finishTurn();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _turn.dispose();
    _focus.dispose();
    _imageTransform.dispose();
    _view.dispose();
    _model?.dispose();
    super.dispose();
  }

  void _moveTo(_View target) {
    _turn.stop();
    if (_imageMode ||
        _model == null ||
        MediaQuery.disableAnimationsOf(context) ||
        !TickerMode.valuesOf(context).enabled) {
      _target = target;
      _view.value = target;
      return;
    }
    _from = _view.value;
    // Use the shortest turn, even after several full drag rotations.
    final delta = (target.yaw - _from.yaw + math.pi) % (2 * math.pi) - math.pi;
    _target = (yaw: _from.yaw + delta, pitch: target.pitch, zoom: target.zoom);
    _turn.forward(from: 0);
  }

  void _face(bool wechat) {
    _resetImage();
    setState(() => _wechat = wechat);
    _moveTo((yaw: wechat ? 0.0 : math.pi, pitch: 0.0, zoom: 1.0));
  }

  void _resetImage() {
    final matrix = _imageTransform.value.clone()..setIdentity();
    _imageTransform.value = matrix;
  }

  void _reset() {
    _resetImage();
    setState(() => _wechat = true);
    _moveTo(_initial);
  }

  void _zoom(double factor) {
    if (_imageMode) {
      final matrix = _imageTransform.value.clone();
      final scale = matrix.getMaxScaleOnAxis();
      final next = (scale * factor).clamp(1.0, 4.0);
      final size = _focus.context?.size;
      final center = size == null
          ? Offset.zero
          : _imageTransform.toScene(size.center(Offset.zero));
      matrix
        ..translateByDouble(center.dx, center.dy, 0, 1)
        ..scaleByDouble(next / scale, next / scale, 1, 1)
        ..translateByDouble(-center.dx, -center.dy, 0, 1);
      _imageTransform.value = matrix;
      return;
    }
    _turn.stop();
    _syncFace();
    final v = _view.value;
    _view.value = (
      yaw: v.yaw,
      pitch: v.pitch,
      zoom: (v.zoom * factor).clamp(_minZoom, _maxZoom),
    );
  }

  void _rotate(double yaw, double pitch) {
    _turn.stop();
    final v = _view.value;
    _view.value = (
      yaw: (v.yaw + yaw) % (2 * math.pi),
      pitch: (v.pitch + pitch).clamp(-0.9, 0.9),
      zoom: v.zoom,
    );
    _syncFace();
  }

  void _syncFace() {
    final wechat = math.cos(_view.value.yaw) >= 0;
    if (wechat != _wechat) setState(() => _wechat = wechat);
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (_imageMode) {
      switch (event.logicalKey) {
        case LogicalKeyboardKey.equal:
        case LogicalKeyboardKey.numpadAdd:
          _zoom(1.15);
        case LogicalKeyboardKey.minus:
        case LogicalKeyboardKey.numpadSubtract:
          _zoom(1 / 1.15);
        case LogicalKeyboardKey.home:
          _resetImage();
        case LogicalKeyboardKey.space:
          _face(!_wechat);
        default:
          return KeyEventResult.ignored;
      }
      return KeyEventResult.handled;
    }
    if (_model == null) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowLeft:
        _rotate(-0.12, 0);
      case LogicalKeyboardKey.arrowRight:
        _rotate(0.12, 0);
      case LogicalKeyboardKey.arrowUp:
        _rotate(0, -0.10);
      case LogicalKeyboardKey.arrowDown:
        _rotate(0, 0.10);
      case LogicalKeyboardKey.space:
        _face(!_wechat);
      case LogicalKeyboardKey.home:
        _reset();
      case LogicalKeyboardKey.equal:
      case LogicalKeyboardKey.numpadAdd:
        _zoom(1.15);
      case LogicalKeyboardKey.minus:
      case LogicalKeyboardKey.numpadSubtract:
        _zoom(1 / 1.15);
      default:
        return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact =
            widget.compact ||
            constraints.maxWidth < 480 ||
            MediaQuery.textScalerOf(context).scale(14) > 20;
        _compactLayout = compact;
        final imageMode = _imageMode;
        final controls = _controls(imageMode);
        final viewport = _viewport(compact, imageMode);
        final beside = compact && constraints.maxWidth >= 520;
        final scheme = Theme.of(context).colorScheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.strings.aboutThanks, textAlign: TextAlign.center),
            const SizedBox(height: AppDesignTokens.spacing16),
            if (beside)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: viewport),
                  const SizedBox(width: AppDesignTokens.spacing16),
                  Expanded(child: controls),
                ],
              )
            else if (compact) ...[
              controls,
              const SizedBox(height: AppDesignTokens.spacing16),
              viewport,
            ] else ...[
              viewport,
              const SizedBox(height: AppDesignTokens.spacing12),
              controls,
            ],
            const SizedBox(height: AppDesignTokens.spacing12),
            Semantics(
              liveRegion: _failed,
              child: Text(
                _failed
                    ? widget.strings.aboutPaymentModelUnavailable
                    : compact && imageMode
                    ? (widget.strings.isZh
                          ? '使用按钮缩放 · 上下滑动查看更多'
                          : 'Use the zoom buttons · Scroll to see all options')
                    : imageMode
                    ? widget.strings.aboutPaymentImageHint
                    : widget.strings.aboutPaymentModelHint,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _viewport(bool compact, bool imageMode) => LayoutBuilder(
    builder: (context, bounds) {
      final minimum = compact && imageMode ? 180.0 : 120.0;
      final maximum = math.max(
        minimum,
        math.min(compact ? 320.0 : 420.0, widget.maxViewportHeight),
      );
      return SizedBox(
        height: (bounds.maxWidth * 1.04).clamp(minimum, maximum),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(AppDesignTokens.menuRadius),
          child: _focusSurface(
            imageMode
                ? _originalImage(interactive: !compact)
                : _model == null
                ? Center(
                    child: Semantics(
                      label: widget.strings.aboutPaymentLoading,
                      child: const CircularProgressIndicator(),
                    ),
                  )
                : _modelSurface(),
          ),
        ),
      );
    },
  );

  Widget _controls(bool imageMode) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth < 360 ||
              MediaQuery.textScalerOf(context).scale(14) > 20) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _faceButton(true),
                const SizedBox(height: AppDesignTokens.spacing8),
                _faceButton(false),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: _faceButton(true)),
              const SizedBox(width: AppDesignTokens.spacing8),
              Expanded(child: _faceButton(false)),
            ],
          );
        },
      ),
      const SizedBox(height: AppDesignTokens.spacing8),
      Wrap(
        alignment: WrapAlignment.center,
        spacing: AppDesignTokens.spacing8,
        runSpacing: AppDesignTokens.spacing8,
        children: [
          _tool(
            'payment_zoom_out',
            Icons.remove_rounded,
            widget.strings.aboutPaymentZoomOut,
            () => _zoom(1 / 1.15),
          ),
          _tool(
            'payment_reset',
            Icons.restart_alt_rounded,
            widget.strings.aboutPaymentResetView,
            imageMode ? _resetImage : _reset,
          ),
          _tool(
            'payment_zoom_in',
            Icons.add_rounded,
            widget.strings.aboutPaymentZoomIn,
            () => _zoom(1.15),
          ),
        ],
      ),
      if (!_failed)
        TextButton.icon(
          key: const ValueKey('payment_original_toggle'),
          style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
          onPressed: () {
            _finishTurn();
            _resetImage();
            setState(() => _original = !imageMode);
          },
          icon: Icon(
            imageMode ? Icons.view_in_ar_outlined : Icons.qr_code_2_rounded,
          ),
          label: Text(
            imageMode
                ? widget.strings.aboutPaymentBackToModel
                : widget.strings.aboutPaymentViewOriginal,
            textAlign: TextAlign.center,
          ),
        ),
    ],
  );

  Widget _faceButton(bool wechat) => MergeSemantics(
    child: Semantics(
      selected: _wechat == wechat,
      child: OutlinedButton.icon(
        key: ValueKey(wechat ? 'payment_wechat' : 'payment_alipay'),
        onPressed: () => _face(wechat),
        style:
            (_wechat == wechat
                    ? FilledButtonTheme.of(context).style ?? const ButtonStyle()
                    : const ButtonStyle())
                .copyWith(
                  minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
                ),
        icon: Icon(
          _wechat == wechat ? Icons.check_rounded : Icons.qr_code_2_rounded,
          size: 18,
        ),
        label: Text(
          wechat ? widget.strings.aboutWxTitle : widget.strings.aboutZfbTitle,
          textAlign: TextAlign.center,
        ),
      ),
    ),
  );

  Widget _tool(String key, IconData icon, String label, VoidCallback action) =>
      IconButton(
        key: ValueKey(key),
        constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
        tooltip: label,
        onPressed: !_imageMode && _model == null ? null : action,
        icon: Icon(icon),
      );

  Widget _focusSurface(Widget child) => Focus(
    canRequestFocus: false,
    onKeyEvent: _onKey,
    child: FocusableActionDetector(
      focusNode: _focus,
      enabled: _imageMode || _model != null,
      onShowFocusHighlight: (show) {
        if (show != _showFocus) setState(() => _showFocus = show);
      },
      child: Listener(
        onPointerDown: (_) => _focus.requestFocus(),
        child: DecoratedBox(
          key: const ValueKey('payment_focus_frame'),
          position: DecorationPosition.foreground,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppDesignTokens.menuRadius),
            border: _showFocus
                ? Border.all(
                    color: Theme.of(context).colorScheme.primary,
                    width: 3,
                  )
                : null,
          ),
          child: child,
        ),
      ),
    ),
  );

  Widget _modelSurface() => MouseRegion(
    cursor: SystemMouseCursors.grab,
    child: Listener(
      onPointerDown: (_) => _focus.requestFocus(),
      onPointerSignal: (event) {
        if (event is PointerScrollEvent) {
          GestureBinding.instance.pointerSignalResolver.register(event, (
            event,
          ) {
            final scroll = event as PointerScrollEvent;
            _zoom(math.exp(-scroll.scrollDelta.dy * 0.0015));
          });
        }
      },
      child: GestureDetector(
        key: const ValueKey('payment_model_gesture'),
        behavior: HitTestBehavior.opaque,
        onScaleStart: (details) {
          _turn.stop();
          _gestureStart = _view.value;
          _gestureOrigin = details.localFocalPoint;
        },
        onScaleUpdate: (details) {
          final delta = details.localFocalPoint - _gestureOrigin;
          _view.value = (
            yaw: (_gestureStart.yaw + delta.dx * 0.012) % (2 * math.pi),
            pitch: (_gestureStart.pitch - delta.dy * 0.008).clamp(-0.9, 0.9),
            zoom: (_gestureStart.zoom * details.scale).clamp(
              _minZoom,
              _maxZoom,
            ),
          );
          _syncFace();
        },
        child: ValueListenableBuilder<_View>(
          valueListenable: _view,
          builder: (context, view, _) => Semantics(
            label: _faceLabel,
            hint: widget.strings.aboutPaymentKeyboardHint,
            image: true,
            child: RepaintBoundary(
              key: const ValueKey('payment_model_canvas'),
              child: CustomPaint(
                painter: PaymentModelPainter(
                  model: _model!,
                  yaw: view.yaw,
                  pitch: view.pitch,
                  zoom: view.zoom,
                ),
                child: const SizedBox.expand(),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Widget _originalImage({required bool interactive}) {
    final image = Center(
      child: Image.asset(
        _image,
        key: ValueKey(_image),
        fit: BoxFit.contain,
        semanticLabel: _faceLabel,
        errorBuilder: (context, error, stack) => Padding(
          padding: const EdgeInsets.all(24),
          child: Text(widget.strings.aboutPaymentImageUnavailable),
        ),
      ),
    );
    if (interactive) {
      return InteractiveViewer(
        transformationController: _imageTransform,
        key: ValueKey('payment_original_$_wechat'),
        minScale: 1,
        maxScale: 4,
        child: image,
      );
    }
    // Keep vertical drags available to the dialog's scroll view. Explicit zoom
    // buttons and keyboard actions still transform the original payment image.
    return ClipRect(
      child: ValueListenableBuilder(
        valueListenable: _imageTransform,
        child: image,
        builder: (context, transform, child) => Transform(
          key: ValueKey('payment_original_$_wechat'),
          transform: transform,
          child: child,
        ),
      ),
    );
  }
}
