import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:material_ui/material_ui.dart';

import 'backdrop_lens.dart';

/// The row of items plus the moving selection capsule ("droplet").
///
/// This widget only owns the motion; what the capsule looks like comes from
/// [indicatorBuilder] / [indicatorBelowBuilder] and what the items look like
/// from [itemBuilder]. Behaviour:
///
///  * tapping another item makes the capsule flow there with a velocity-aware
///    physical spring and a modest stretch;
///  * dragging horizontally moves the capsule with the finger; on release it
///    snaps to the nearest item;
///  * while a finger is down (press-and-hold, drag) or during a tap the
///    capsule grows and turns into glass. The amount (0..1) is passed to the
///    builders as `glass`.
class DropletTrack extends StatefulWidget {
  /// Creates the track.
  const DropletTrack({
    super.key,
    required this.slotCount,
    required this.selectedSlot,
    required this.onSlotSelected,
    required this.itemBuilder,
    required this.capsuleHeight,
    required this.indicatorBuilder,
    this.indicatorBelowBuilder,
    this.onSlotTap,
    this.maxOverhang = 0,
    this.minGlassHeight = 0,
    this.onActiveChanged,
  });

  /// Number of items.
  final int slotCount;

  /// Currently selected item. When it changes from outside the capsule
  /// animates there.
  final int selectedSlot;

  /// Called when a selection is made (tap or end of a drag). Also called for
  /// a tap on the already selected item so apps can e.g. pop to root.
  final ValueChanged<int> onSlotSelected;

  /// Builds an item. Must only change its color with `active`: both layers
  /// are drawn on top of each other.
  final Widget Function(BuildContext context, int slot, bool active)
      itemBuilder;

  /// Height of the resting capsule.
  final double capsuleHeight;

  /// The glass lens drawn ABOVE the items. `glass` is 0 at rest and 1 while
  /// pressed / dragging / mid-switch.
  final Widget Function(BuildContext context, double glass) indicatorBuilder;

  /// The resting capsule drawn BELOW the items (a fill painted above an icon
  /// would wash it out).
  final Widget Function(BuildContext context, double glass)?
      indicatorBelowBuilder;

  /// Lets the owner take over a tap / drag release on an item (return
  /// `true`): the selection does not change and the capsule returns to the
  /// current item — useful for "action" items that open a sheet.
  final bool Function(int slot)? onSlotTap;

  /// How far the capsule may stick out of the row on the first / last item,
  /// so it sits concentric with the rounded ends of the bar.
  final double maxOverhang;

  /// The glass droplet is never shorter than this while it moves or is held
  /// (usually the bar's height), even when fast movement flattens it.
  final double minGlassHeight;

  /// `true` while the user interacts (drag, hold, briefly after a tap) — the
  /// bar uses it to grow slightly.
  final ValueChanged<bool>? onActiveChanged;

  @override
  State<DropletTrack> createState() => _DropletTrackState();
}

class _DropletTrackState extends State<DropletTrack>
    with TickerProviderStateMixin {
  /// Physical slot position. This unbounded controller retains the current
  /// position and velocity when a selection is retargeted, so interruptions do
  /// not snap the droplet or discard momentum.
  late final AnimationController _anim;

  /// Spring-driven pressure (0 at rest, 1 while pressed). It is intentionally
  /// unbounded internally so the spring can overshoot without clipping its
  /// state; visual consumers clamp the finite value to safe ranges.
  late final AnimationController _dragAnim;

  static const _selectionSpring = SpringDescription(
    mass: 1,
    stiffness: 700,
    damping: 42,
  );
  static const _pressureSpring = SpringDescription(
    mass: 1,
    stiffness: 430,
    damping: 30,
  );
  static const _springTolerance =
      Tolerance(distance: 0.00001, velocity: 0.0001);

  /// 0→1 while the droplet is MOVING; when the finger stops the speed stretch
  /// eases out with it. Fast forward, slow reverse.
  late final AnimationController _moveAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 50),
    reverseDuration: const Duration(milliseconds: 220),
  )..addListener(() => setState(() {}));

  /// Pulse for a tap on the already selected item.
  late final AnimationController _pulseAnim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 120),
    reverseDuration: const Duration(milliseconds: 250),
  )
    ..addListener(() => setState(() {}))
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed) _pulseAnim.reverse();
    });

  /// Fires shortly after the last drag event: the finger has stopped.
  Timer? _stillTimer;

  /// Ends the short "active" phase after a tap.
  Timer? _bumpTimer;

  double _from = 0;
  double _to = 0;

  /// Droplet position during a drag; `null` when not dragging.
  double? _dragPos;

  /// Item the droplet moved to on pointer DOWN, before the tap is confirmed.
  /// The selection only changes when the finger is lifted over it; otherwise
  /// the droplet returns to the selected item.
  int? _preview;

  /// Set when the tap of the current pointer was delivered.
  bool _tapCommitted = false;

  /// The drag started from a previewed item (see [_preview]).
  bool _dragFromPreview = false;

  /// The droplet really moved during the current drag.
  bool _dragMoved = false;

  /// Stretch caused by drag speed (0..1). Rises instantly, decays smoothly.
  double _dragStretch = 0;

  /// Signed slot-per-second pointer speed used only as the release spring's
  /// initial velocity.
  double _dragVelocity = 0;

  /// Timestamp of the previous drag event, so speed does not depend on the
  /// frame rate.
  Duration? _lastMoveTs;

  /// Last pointer location in normalized track coordinates; it anchors the
  /// pressure-localized backdrop lens without changing drag/selection rules.
  double _fingerX = 0.5;
  double _fingerY = 0.5;

  @override
  void initState() {
    super.initState();
    _from = _to = widget.selectedSlot.toDouble();
    _anim = AnimationController.unbounded(
      vsync: this,
      value: _to,
    )..addListener(() => setState(() {}));
    _dragAnim = AnimationController.unbounded(
      vsync: this,
      value: 0,
    )..addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(covariant DropletTrack old) {
    super.didUpdateWidget(old);
    if (widget.selectedSlot != old.selectedSlot &&
        widget.selectedSlot.toDouble() != _to &&
        _dragPos == null) {
      _goTo(widget.selectedSlot);
    }
  }

  @override
  void dispose() {
    _stillTimer?.cancel();
    _bumpTimer?.cancel();
    _anim.dispose();
    _dragAnim.dispose();
    _moveAnim.dispose();
    _pulseAnim.dispose();
    super.dispose();
  }

  void _noteMovement() {
    _moveAnim.forward();
    _stillTimer?.cancel();
    _stillTimer = Timer(const Duration(milliseconds: 150), () {
      if (mounted) {
        _dragVelocity = 0;
        _moveAnim.reverse();
      }
    });
  }

  double _finite(double value, double fallback) =>
      value.isFinite ? value : fallback;

  double _unit(double value) =>
      _finite(value, 0).clamp(0.0, 1.0).toDouble();

  void _setFingerPosition(Offset position, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    _fingerX = _unit(position.dx / size.width);
    _fingerY = _unit(position.dy / size.height);
  }

  /// Current droplet position in slot units (fractional). Do not clamp the
  /// physical controller here: a small spring overshoot is intentional.
  double get _pos {
    final drag = _dragPos;
    if (drag != null) return drag;
    return _finite(_anim.value, _to);
  }

  void _goTo(int slot) {
    final dragPosition = _dragPos;
    _from = _pos;
    _to = slot.toDouble();
    final start = dragPosition ?? _finite(_anim.value, _from);
    final velocity = dragPosition != null
        ? _finite(_dragVelocity, 0)
        : _finite(_anim.velocity, 0);
    _dragPos = null;
    _anim.animateWith(
      SpringSimulation(
        _selectionSpring,
        start,
        _to,
        velocity,
        tolerance: _springTolerance,
      ),
    );
  }

  void _pressTo(double target) {
    final start = _finite(_dragAnim.value, 0);
    final velocity = _finite(_dragAnim.velocity, 0);
    _dragAnim.animateWith(
      SpringSimulation(
        _pressureSpring,
        start,
        target.clamp(0.0, 1.0).toDouble(),
        velocity,
        tolerance: _springTolerance,
      ),
    );
  }

  /// Marks the bar as active for a short moment (tap, switch, end of hold).
  void _bump([Duration d = const Duration(milliseconds: 300)]) {
    widget.onActiveChanged?.call(true);
    _bumpTimer?.cancel();
    _bumpTimer = Timer(d, () {
      if (mounted && _dragPos == null) widget.onActiveChanged?.call(false);
    });
  }

  void _handleTap(int slot) {
    _bump();
    _tapCommitted = true;
    final previewed = _preview == slot;
    _preview = null;
    if (widget.onSlotTap?.call(slot) ?? false) {
      // An action item: the droplet goes back to the selected item.
      if (_to.round() != widget.selectedSlot) _goTo(widget.selectedSlot);
      return;
    }
    if (slot != _to.round()) {
      _goTo(slot);
    } else if (!previewed) {
      _pulseAnim.forward(from: 0);
    }
    widget.onSlotSelected(slot);
  }

  /// Pointer DOWN on another item: the droplet slides there right away, but
  /// nothing is selected until the finger is lifted (like iOS 26).
  void _startPreview(int slot) {
    _tapCommitted = false;
    _preview = null;
    if (slot == _to.round()) return;
    _preview = slot;
    _bump();
    _goTo(slot);
  }

  /// After the pointer is lifted: if no tap was delivered (the finger moved
  /// away, the gesture was cancelled, ...) the previewed droplet returns.
  void _settlePreview() {
    if (!mounted || _tapCommitted || _dragPos != null) return;
    if (_preview == null) return;
    _preview = null;
    if (_to.round() != widget.selectedSlot) _goTo(widget.selectedSlot);
  }

  void _endDrag() {
    if (!mounted) return;
    final drag = _dragPos;
    // The drag never started (the gesture arena gave the pointer to the tap).
    if (drag == null) return;
    _stillTimer?.cancel();
    _moveAnim.reverse();
    _pressTo(0);
    widget.onActiveChanged?.call(false);
    // A "drag" that never moved sideways (the finger slid off the bar
    // vertically and the tap was cancelled) must not select the previewed
    // item — the droplet goes back.
    if (_dragFromPreview && !_dragMoved) {
      setState(() => _goTo(widget.selectedSlot));
      return;
    }
    final nearest = drag.round().clamp(0, widget.slotCount - 1);
    if (widget.onSlotTap?.call(nearest) ?? false) {
      setState(() => _goTo(widget.selectedSlot));
      return;
    }
    final changed = nearest != widget.selectedSlot;
    setState(() => _goTo(nearest));
    if (changed) widget.onSlotSelected(nearest);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final slotW = box.maxWidth / widget.slotCount;

        // Stretch: a sine that peaks mid-way during a tap animation (longer
        // jumps stretch more, at most 65% of a fast drag so a long jump does
        // not turn the capsule into a long bar), or the finger speed while
        // dragging.
        final slideProgress = _from == _to
            ? 0.0
            : ((_pos - _from) / (_to - _from)).clamp(0.0, 1.0).toDouble();
        final animStretch = _anim.isAnimating
            ? 0.65 *
                math.sin(math.pi * slideProgress) *
                ((_to - _from).abs() / 2).clamp(0.0, 1.0)
            : 0.0;
        final s = math.max(animStretch, _dragStretch * _moveAnim.value);

        final dragT = Curves.easeOut.transform(_unit(_dragAnim.value));
        final pulseT = Curves.easeOut.transform(_pulseAnim.value);
        final press = math.max(dragT, pulseT);

        // The capsule also turns into glass while sliding after a tap: full
        // glass half-way, plain capsule again when it arrives.
        final slideGlass = _anim.isAnimating
            ? math.sin(math.pi * slideProgress).clamp(0.0, 1.0).toDouble()
            : 0.0;
        final glass = math.max(press, slideGlass);

        // The capsule is exactly one slot wide plus the overhang on each side,
        // so on the first/last item it is concentric with the bar's ends.
        final w = slotW + 2 * widget.maxOverhang;
        final h = widget.capsuleHeight;

        // Droplet deformation: stretches horizontally and flattens with the
        // finger's speed. While the finger is down it keeps one full size —
        // it does NOT shrink when the finger stops; only the stretch eases
        // out. A tap pulse grows it a little less.
        final grow = math.max(dragT, 0.55 * pulseT);
        // 0.36 (was 0.45): a fast drag stretched the droplet too far.
        final sx = (1 + 0.36 * s) * (1 + 0.08 * grow);
        // 0.28: with the 54 high capsule this keeps the held droplet as tall
        // as before (about 69); 0.355 made it stick out too far. As glass it
        // never gets shorter than [minGlassHeight].
        final minSy =
            1 + (math.max(widget.minGlassHeight / h, 1.0) - 1) * glass;
        final sy = math.max((1 - 0.14 * s) * (1 + 0.10 * grow), minSy);

        // Clamp by the STRETCHED width so a stretched droplet pushes against
        // the bar's end instead of sliding out of it. As glass it may stick
        // out further — on iOS 26 the bar's edge shows through the droplet.
        final halfW = w * sx / 2;
        final overhang = widget.maxOverhang + 9 * glass;
        final centerX = (slotW * (_pos + 0.5)).clamp(
          math.min(halfW - overhang, box.maxWidth + overhang - halfW),
          math.max(halfW - overhang, box.maxWidth + overhang - halfW),
        ).toDouble();
        final left = centerX - w / 2;
        final top = (box.maxHeight - h) / 2;
        final dropRect = Rect.fromCenter(
          center: Offset(centerX, top + h / 2),
          width: w * sx,
          height: h * sy,
        );

        // Keep the backdrop refraction local to the active droplet. The offset
        // is the affine focal correction: it keeps the touched source point
        // under the same screen point as magnification changes.
        final magnifierWidth = math.min(box.maxWidth, w * sx).toDouble();
        final magnifierHeight = math.min(box.maxHeight, h * sy).toDouble();
        final magnifierCenter = Offset(
          centerX.clamp(
            magnifierWidth / 2,
            box.maxWidth - magnifierWidth / 2,
          ).toDouble(),
          (box.maxHeight / 2).clamp(
            magnifierHeight / 2,
            box.maxHeight - magnifierHeight / 2,
          ).toDouble(),
        );
        final magnifierFocus = Offset(
          _fingerX * box.maxWidth,
          _fingerY * box.maxHeight,
        );

        // Items are drawn twice: all unselected below, all selected on top but
        // clipped to the droplet — so only the part under the droplet takes
        // the selected color and the color flows as the droplet moves.
        Widget itemAt(int i, {required bool active}) => Transform.scale(
              // At rest the selected item is slightly larger (iOS 26); under the
              // glass keeps a subtle positive magnification instead of minifying.
              scale: 1 +
                  (0.06 - 0.006 * _unit(glass)) *
                      (1 - (_pos - i).abs()).clamp(0.0, 1.0),
              child: widget.itemBuilder(context, i, active),
            );

        Widget capsule(Widget child) => Positioned(
              left: left,
              top: top,
              child: IgnorePointer(
                child: Transform(
                  alignment: Alignment.center,
                  transform: Matrix4.diagonal3Values(sx, sy, 1),
                  child: SizedBox(width: w, height: h, child: child),
                ),
              ),
            );

        // The Listener sits outside the gesture arena so press-and-hold can be
        // tracked without competing with the tap / drag recognizers.
        return Listener(
          onPointerDown: (e) {
            if (!mounted) return;
            _setFingerPosition(e.localPosition, box.biggest);
            _startPreview(
              (e.localPosition.dx / slotW).floor().clamp(
                    0,
                    widget.slotCount - 1,
                  ),
            );
            _pressTo(1);
            _bumpTimer?.cancel();
            if (_preview == null) widget.onActiveChanged?.call(true);
          },
          onPointerMove: (e) {
            if (!mounted) return;
            _setFingerPosition(e.localPosition, box.biggest);
            if (mounted && _dragAnim.value.abs() > 0.01) setState(() {});
          },
          onPointerUp: (_) {
            if (!mounted) return;
            if (_dragPos == null) {
              _pressTo(0);
              _bump(const Duration(milliseconds: 150));
            }
            // The tap (if any) is delivered later in this same event; check
            // afterwards whether the preview has to be undone.
            scheduleMicrotask(_settlePreview);
          },
          onPointerCancel: (_) {
            if (!mounted) return;
            if (_dragPos == null) {
              _pressTo(0);
              _bump(const Duration(milliseconds: 150));
            }
            scheduleMicrotask(_settlePreview);
          },
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onHorizontalDragStart: (d) {
              // The drag takes over; its release decides the selection.
              _dragFromPreview = _preview != null;
              _dragMoved = false;
              _preview = null;
              _anim.stop();
              _pressTo(1);
              _bumpTimer?.cancel();
              widget.onActiveChanged?.call(true);
              _lastMoveTs = d.sourceTimeStamp;
              _dragStretch = 0;
              _dragVelocity = 0;
              setState(() => _dragPos = _pos);
            },
            onHorizontalDragUpdate: (d) {
              _setFingerPosition(d.localPosition, box.biggest);
              final delta = d.primaryDelta ?? 0;
              final prev = _dragPos ?? _pos;
              final next = (prev + delta / slotW).clamp(
                0.0,
                (widget.slotCount - 1).toDouble(),
              );
              // Only REAL droplet movement counts — pushing against the last
              // item must not inflate the stretch.
              final moved = (next - prev).abs();
              if (moved > 0) {
                _dragMoved = true;
                _noteMovement();
              }
              // Speed from real time (slots/second), independent of frame
              // rate; dt is clamped so a pause does not fake a slow event.
              double dtSec = 1 / 60;
              final ts = d.sourceTimeStamp;
              final last = _lastMoveTs;
              if (ts != null && last != null) {
                dtSec = ((ts - last).inMicroseconds / 1e6).clamp(
                  1 / 250,
                  1 / 30,
                );
              }
              if (ts != null) _lastMoveTs = ts;
              _dragVelocity = ((next - prev) / dtSec)
                  .clamp(-12.0, 12.0)
                  .toDouble();
              final target = (moved / dtSec / 6).clamp(0.0, 1.0);
              // Time-based asymmetric smoothing: raw per-event speed is noisy
              // and made the droplet shake. Fast rise (~30 ms), slow decay
              // (~150 ms); identical on 60 and 120 Hz.
              final tau = target > _dragStretch ? 0.03 : 0.15;
              final k = 1 - math.exp(-dtSec / tau);
              setState(() {
                _dragPos = next;
                _dragStretch += (target - _dragStretch) * k;
              });
            },
            onHorizontalDragEnd: (_) => _endDrag(),
            onHorizontalDragCancel: _endDrag,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                if (widget.indicatorBelowBuilder != null)
                  capsule(widget.indicatorBelowBuilder!(context, glass)),
                // Sample only the scene; both icon-color layers paint afterwards.
                if (glass > 0.01 && magnifierWidth > 0 && magnifierHeight > 0)
                  Positioned(
                    left: magnifierCenter.dx - magnifierWidth / 2,
                    top: magnifierCenter.dy - magnifierHeight / 2,
                    width: magnifierWidth,
                    height: magnifierHeight,
                    child: IgnorePointer(
                      child: GlassBackdropLens(
                        magnifierKey: const ValueKey('hosted-droplet-backdrop-lens'),
                        size: Size(magnifierWidth, magnifierHeight),
                        focus: magnifierFocus - magnifierCenter +
                            Offset(magnifierWidth / 2, magnifierHeight / 2),
                        activation: glass,
                      ),
                    ),
                  ),
                Row(
                  children: [
                    for (var i = 0; i < widget.slotCount; i++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _handleTap(i),
                          child: itemAt(i, active: false),
                        ),
                      ),
                  ],
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: ClipPath(
                      // 2 px inside the glass so the clip never leaks color
                      // outside the lens outline.
                      clipper: _StadiumClipper(dropRect.deflate(2)),
                      child: Row(
                        children: [
                          for (var i = 0; i < widget.slotCount; i++)
                            Expanded(child: itemAt(i, active: true)),
                        ],
                      ),
                    ),
                  ),
                ),
                // Only surface reflection paints above the sharp icon rows.
                capsule(widget.indicatorBuilder(context, glass)),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Clips to a stadium (fully rounded ends) — the droplet's shape.
class _StadiumClipper extends CustomClipper<Path> {
  const _StadiumClipper(this.rect);

  final Rect rect;

  @override
  Path getClip(Size size) => Path()
    ..addRRect(
      RRect.fromRectAndRadius(rect, Radius.circular(rect.shortestSide / 2)),
    );

  @override
  bool shouldReclip(_StadiumClipper old) => old.rect != rect;
}
