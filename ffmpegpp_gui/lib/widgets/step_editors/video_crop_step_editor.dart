import 'dart:io';
import 'dart:math' as math;

// [FIX H-13 快修] shouldRepaint 里用了 listEquals，但它不在 material/widgets 的
// 导出面里，缺这一行是**编译错误**（会让 flutter build 直接失败）。
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';
import '../../services/frame_preview.dart';
import '../../theme/app_control_style.dart';
import '../../theme/app_semantic_colors.dart';
import '../app_alert_dialog.dart';
import '../app_slider.dart';
import 'editor_kit.dart' show editorControlDensity;

class VideoCropStepEditor extends StatefulWidget {
  final Map<String, dynamic> params;
  final VoidCallback onChanged;
  final String videoPath;
  final int videoWidth;
  final int videoHeight;
  final double fps;
  final bool isZh;

  /// Null uses the default generator with diagnostics from AppState.
  /// Custom loaders retain their original signatures for deterministic tests.
  final Future<String?> Function(String, double, {int width})? generatePreview;
  final Future<String?> Function(String, double)? generateFullFrame;

  const VideoCropStepEditor({
    super.key,
    required this.params,
    required this.onChanged,
    required this.videoPath,
    required this.videoWidth,
    required this.videoHeight,
    required this.fps,
    this.isZh = true,
    this.generatePreview,
    this.generateFullFrame,
  });

  @override
  State<VideoCropStepEditor> createState() => _VideoCropStepEditorState();
}

class _VideoCropStepEditorState extends State<VideoCropStepEditor> {
  Map<String, dynamic> get p => widget.params;
  late TextEditingController _frameCtrl;
  String? _framePath;
  Future<String?>? _fullFrame;
  double? _previewTime;
  int? _previewFrameNumber;
  int _frameRequest = 0;
  bool _extracting = false;
  bool _selectionOpen = false;

  @override
  void initState() {
    super.initState();
    p.putIfAbsent('crop_mode', () => 'keep');
    p.putIfAbsent('frame_number', () => 0);
    p.putIfAbsent('regions', () => <Map<String, dynamic>>[]);
    p.putIfAbsent('crop_x', () => 0);
    p.putIfAbsent('crop_y', () => 0);
    p.putIfAbsent('crop_w', () => widget.videoWidth);
    p.putIfAbsent('crop_h', () => widget.videoHeight);
    _frameCtrl = TextEditingController(text: '${(p['frame_number'] as num?)?.toInt() ?? 0}');
  }

  @override
  void didUpdateWidget(covariant VideoCropStepEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.videoPath != widget.videoPath ||
        oldWidget.videoWidth != widget.videoWidth ||
        oldWidget.videoHeight != widget.videoHeight ||
        oldWidget.fps != widget.fps ||
        !identical(oldWidget.params, widget.params) ||
        (_previewFrameNumber != null &&
            _previewFrameNumber != _frameNumber)) {
      _invalidatePreview();
      _frameCtrl.text = '$_frameNumber';
    }
  }

  void _invalidatePreview() {
    _frameRequest++;
    _framePath = null;
    _fullFrame = null;
    _previewTime = null;
    _previewFrameNumber = null;
    _extracting = false;
  }

  @override
  void dispose() {
    _frameCtrl.dispose();
    super.dispose();
  }

  void _update(String key, dynamic value) {
    setState(() => p[key] = value);
    widget.onChanged();
  }

  int get _frameNumber => (p['frame_number'] as num?)?.toInt() ?? 0;

  double get _frameTime {
    final fps = widget.fps > 0 ? widget.fps : 30.0;
    return _frameNumber / fps;
  }

  Future<void> _extractFrame() async {
    if (!mounted) return;
    setState(() {
      _invalidatePreview();
      _extracting = true;
      _previewTime = _frameTime;
      _previewFrameNumber = _frameNumber;
    });
    final request = _frameRequest;
    String? thumbPath;
    try {
      final generate = widget.generatePreview;
      thumbPath = generate != null
          ? await generate(widget.videoPath, _previewTime!, width: 480)
          : await FramePreview.generatePreview(
              widget.videoPath, _previewTime!, width: 480,
              trace: context.read<AppState>().diagnosticTrace,
            );
    } catch (_) {
      // A failed extraction leaves the editor ready to retry.
    }
    if (!mounted || request != _frameRequest) {
      return;
    }
    setState(() {
      _framePath = thumbPath;
      _extracting = false;
    });
  }

  Future<String?> _loadFullFrame(String videoPath, double time) async {
    if (!mounted) return null;
    try {
      final generate = widget.generateFullFrame;
      return generate != null
          ? await generate(videoPath, time)
          : await FramePreview.generateFullFrame(
              videoPath, time, trace: context.read<AppState>().diagnosticTrace,
            );
    } catch (_) {
      // Selection remains usable with its low resolution preview.
      return null;
    }
  }

  List<Rect> _regionsFromParams() {
    final raw = p['regions'];
    if (raw is! List) return [];
    return raw.map((r) {
      if (r is! Map) return Rect.zero;
      return Rect.fromLTWH(
        (r['x'] as num?)?.toDouble() ?? 0,
        (r['y'] as num?)?.toDouble() ?? 0,
        (r['w'] as num?)?.toDouble() ?? 0,
        (r['h'] as num?)?.toDouble() ?? 0,
      );
    }).where((r) => r.width > 0 && r.height > 0).toList();
  }

  void _saveRegions(List<Rect> regions) {
    final list = regions.map((r) => {
      'x': r.left.round(),
      'y': r.top.round(),
      'w': r.width.round(),
      'h': r.height.round(),
    }).toList();
    p['regions'] = list;
    _computeFinalCrop(regions);
    widget.onChanged();
  }

  void _computeFinalCrop(List<Rect> regions) {
    final vw = widget.videoWidth.toDouble();
    final vh = widget.videoHeight.toDouble();
    final mode = p['crop_mode'] as String? ?? 'keep';

    if (regions.isEmpty) {
      p['crop_x'] = 0;
      p['crop_y'] = 0;
      p['crop_w'] = vw.toInt();
      p['crop_h'] = vh.toInt();
      return;
    }

    if (mode == 'keep') {
      final union = regions.reduce((a, b) => a.expandToInclude(b));
      p['crop_x'] = union.left.round().clamp(0, vw.toInt());
      p['crop_y'] = union.top.round().clamp(0, vh.toInt());
      p['crop_w'] = union.width.round().clamp(1, vw.toInt());
      p['crop_h'] = union.height.round().clamp(1, vh.toInt());
    } else {
      double left = 0, top = 0, right = vw, bottom = vh;
      for (final r in regions) {
        if (r.left <= 1) left = math.max(left, r.right);
        if (r.right >= vw - 1) right = math.min(right, r.left);
        if (r.top <= 1) top = math.max(top, r.bottom);
        if (r.bottom >= vh - 1) bottom = math.min(bottom, r.top);
      }
      if (right <= left) right = vw;
      if (bottom <= top) bottom = vh;
      p['crop_x'] = left.round().clamp(0, vw.toInt());
      p['crop_y'] = top.round().clamp(0, vh.toInt());
      p['crop_w'] = (right - left).round().clamp(1, vw.toInt());
      p['crop_h'] = (bottom - top).round().clamp(1, vh.toInt());
    }
  }

  Future<void> _openSelectionTool() async {
    final framePath = _framePath;
    final time = _previewTime;
    if (framePath == null || time == null || _selectionOpen) {
      return;
    }
    final request = _frameRequest;
    final fullFrame = _fullFrame ??= _loadFullFrame(widget.videoPath, time);
    // Freeze the dialog's source while the editor can receive a new video.
    final dialog = _VideoCropOverlayDialog(
      framePath: framePath,
      fullFrame: fullFrame,
      videoWidth: widget.videoWidth,
      videoHeight: widget.videoHeight,
      cropMode: p['crop_mode'] as String? ?? 'keep',
      initialRegions: _regionsFromParams(),
      isZh: widget.isZh,
    );
    _selectionOpen = true;
    try {
      final regions = await showDialog<List<Rect>>(
        context: context,
        animationStyle: MediaQuery.disableAnimationsOf(context)
            ? AnimationStyle.noAnimation
            : null,
        barrierDismissible: false,
        builder: (ctx) => dialog,
      );
      if (regions != null && mounted && request == _frameRequest) {
        setState(() => _saveRegions(regions));
      }
    } finally {
      _selectionOpen = false;
    }
  }


  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zh = widget.isZh;
    final mode = p['crop_mode'] as String? ?? 'keep';
    final regions = _regionsFromParams();
    final cx = (p['crop_x'] as num?)?.toInt() ?? 0;
    final cy = (p['crop_y'] as num?)?.toInt() ?? 0;
    final cw = (p['crop_w'] as num?)?.toInt() ?? widget.videoWidth;
    final ch = (p['crop_h'] as num?)?.toInt() ?? widget.videoHeight;

    return Padding(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(zh ? '视频裁剪' : 'Video Crop',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: cs.onSurface)),
        const SizedBox(height: 8),

        AppControlGroup(
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'keep', label: Text(zh ? '保留区域' : 'Keep', style: const TextStyle(fontSize: 12))),
              ButtonSegment(value: 'remove', label: Text(zh ? '移除区域' : 'Remove', style: const TextStyle(fontSize: 12))),
            ],
            selected: {mode},
            onSelectionChanged: (v) {
              _update('crop_mode', v.first);
              if (regions.isNotEmpty) {
                setState(() => _computeFinalCrop(regions));
                widget.onChanged();
              }
            },
            style: ButtonStyle(visualDensity: editorControlDensity),
          ),
        ),
        const SizedBox(height: 8),

        Text(zh ? '提取帧' : 'Extract Frame',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: TextField(
            controller: _frameCtrl,
            decoration: InputDecoration(labelText: zh ? '帧号' : 'Frame #'),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (v) {
              final frame = int.tryParse(v) ?? 0;
              if (frame == _frameNumber) {
                return;
              }
              setState(() {
                p['frame_number'] = frame;
                _invalidatePreview();
              });
            },
          )),
          const SizedBox(width: 8),
          ElevatedButton(
            onPressed: _extracting ? null : _extractFrame,
            child: _extracting
                ? SizedBox(width: 16, height: 16, child: AppCircularProgressIndicator(strokeWidth: 2, color: cs.onPrimary))
                : Text(zh ? '提取' : 'Extract', style: const TextStyle(fontSize: 12)),
          ),
        ]),
        const SizedBox(height: 8),

        if (_framePath != null && File(_framePath!).existsSync())
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.file(File(_framePath!), width: double.infinity, height: 160, cacheWidth: 960, fit: BoxFit.contain),
          )
        else
          Container(
            width: double.infinity, height: 100,
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withAlpha(60),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Center(child: Text(zh ? '请先提取帧' : 'Extract a frame first',
                style: TextStyle(fontSize: 11, color: cs.outline))),
          ),
        const SizedBox(height: 8),

        SizedBox(width: double.infinity, child: ElevatedButton.icon(
          onPressed: _framePath != null ? _openSelectionTool : null,
          icon: const Icon(Icons.crop_free, size: 18),
          label: Text(zh ? '打开选择工具' : 'Open Selection Tool', style: const TextStyle(fontSize: 13)),
        )),
        const SizedBox(height: 8),

        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withAlpha(60),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              '${zh ? "选区" : "Regions"}: ${regions.length}  |  '
              '${zh ? "模式" : "Mode"}: ${mode == 'keep' ? (zh ? '保留' : 'Keep') : (zh ? '移除' : 'Remove')}',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cs.onSurface),
            ),
            const SizedBox(height: 4),
            Text(
              'Crop: ${cw}x$ch+$cx+$cy',
              style: TextStyle(fontSize: 11, color: cs.outline, fontFamily: 'monospace'),
            ),
          ]),
        ),
        const SizedBox(height: 8),

        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withAlpha(60),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.info_outline, size: 14, color: cs.outline),
            const SizedBox(width: 8),
            Expanded(child: Text(
              zh ? '保留模式：选中的区域将被保留，其余部分被裁掉。\n移除模式：选中的黑边/边缘区域将被去除。'
                 : 'Keep mode: selected regions are kept, rest is cropped.\nRemove mode: selected edge/bar regions are removed.',
              style: TextStyle(fontSize: 11, color: cs.outline, height: 1.4),
            )),
          ]),
        ),
      ])),
    );
  }
}

class _VideoCropOverlayDialog extends StatefulWidget {
  final String framePath;
  final Future<String?> fullFrame;
  final int videoWidth;
  final int videoHeight;
  final String cropMode;
  final List<Rect> initialRegions;
  final bool isZh;

  const _VideoCropOverlayDialog({
    required this.framePath,
    required this.fullFrame,
    required this.videoWidth,
    required this.videoHeight,
    required this.cropMode,
    required this.initialRegions,
    required this.isZh,
  });

  @override
  State<_VideoCropOverlayDialog> createState() => _VideoCropOverlayDialogState();
}

class _VideoCropOverlayDialogState extends State<_VideoCropOverlayDialog> {
  late List<Rect> _regions;
  final List<List<Rect>> _undoStack = [];
  Offset? _dragStart;
  Rect? _currentDrag;
  int? _activeRegionIdx;
  String? _activeEdge;

  @override
  void initState() {
    super.initState();
    _regions = List.of(widget.initialRegions);
  }

  void _pushUndo() {
    _undoStack.add(List.of(_regions));
  }

  void _undo() {
    if (_undoStack.isEmpty) return;
    setState(() => _regions = _undoStack.removeLast());
  }

  (int, String)? _hitTestEdge(Offset local, double scale, Offset imgOffset) {
    const threshold = 12.0;
    for (int i = _regions.length - 1; i >= 0; i--) {
      final r = _toDisplay(_regions[i], scale, imgOffset);
      final corners = {
        'tl': r.topLeft, 'tr': r.topRight,
        'bl': r.bottomLeft, 'br': r.bottomRight,
      };
      for (final e in corners.entries) {
        if ((local - e.value).distance < threshold) return (i, e.key);
      }
      final edges = <String, bool>{
        'top': (local.dy - r.top).abs() < threshold && local.dx >= r.left && local.dx <= r.right,
        'bottom': (local.dy - r.bottom).abs() < threshold && local.dx >= r.left && local.dx <= r.right,
        'left': (local.dx - r.left).abs() < threshold && local.dy >= r.top && local.dy <= r.bottom,
        'right': (local.dx - r.right).abs() < threshold && local.dy >= r.top && local.dy <= r.bottom,
      };
      for (final e in edges.entries) {
        if (e.value) return (i, e.key);
      }
      if (r.contains(local)) return (i, 'move');
    }
    return null;
  }

  Rect _toDisplay(Rect r, double scale, Offset offset) {
    return Rect.fromLTWH(
      r.left * scale + offset.dx,
      r.top * scale + offset.dy,
      r.width * scale,
      r.height * scale,
    );
  }

  Rect _toVideo(Rect r, double scale, Offset offset) {
    return Rect.fromLTWH(
      ((r.left - offset.dx) / scale).clamp(0, widget.videoWidth.toDouble()),
      ((r.top - offset.dy) / scale).clamp(0, widget.videoHeight.toDouble()),
      (r.width / scale).clamp(1, widget.videoWidth.toDouble()),
      (r.height / scale).clamp(1, widget.videoHeight.toDouble()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zh = widget.isZh;
    final screenSize = MediaQuery.of(context).size;

    return AppModalSurface(
      constraints: const BoxConstraints(),
      insetPadding: EdgeInsets.symmetric(
        horizontal: screenSize.width * 0.05,
        vertical: screenSize.height * 0.05,
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(children: [
            Icon(Icons.crop_free, size: 20, color: cs.primary),
            const SizedBox(width: 8),
            Expanded(
              child: Text(zh ? '选择工具' : 'Selection Tool',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: cs.onSurface)),
            ),
            const SizedBox(width: 8),
            Flexible(child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: widget.cropMode == 'keep' ? cs.sem.successContainer : cs.sem.dangerContainer,
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                widget.cropMode == 'keep' ? (zh ? '保留' : 'KEEP') : (zh ? '移除' : 'REMOVE'),
                style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600,
                  color: widget.cropMode == 'keep' ? cs.sem.success : cs.sem.danger,
                ),
              ),
            )),
            const SizedBox(width: 8),
            IconButton(
              tooltip: zh ? '取消' : 'Cancel',
              constraints: const BoxConstraints(minWidth: 44, minHeight: 44),
              icon: const Icon(Icons.close),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ]),
        ),
        const Divider(height: 1),

        Expanded(child: LayoutBuilder(builder: (ctx, constraints) {
          final vw = widget.videoWidth.toDouble();
          final vh = widget.videoHeight.toDouble();
          final scale = math.min(constraints.maxWidth / vw, constraints.maxHeight / vh);
          final displayW = vw * scale;
          final displayH = vh * scale;
          final offsetX = (constraints.maxWidth - displayW) / 2;
          final offsetY = (constraints.maxHeight - displayH) / 2;
          final imgOffset = Offset(offsetX, offsetY);

          return GestureDetector(
            onPanStart: (d) {
              final local = d.localPosition;
              final hit = _hitTestEdge(local, scale, imgOffset);
              if (hit != null) {
                _activeRegionIdx = hit.$1;
                _activeEdge = hit.$2;
                _pushUndo(); // [FIX H-7] 移动/缩放前都压栈，保存拖动前快照（撤销才有反应）
              } else {
                _activeRegionIdx = null;
                _activeEdge = null;
                // [FIX H-7] 无命中时不提前压栈，避免空白误触塞入无效快照（压栈延后到 onPanEnd 且确认有效矩形）
              }
              _dragStart = local;
              if (_activeRegionIdx == null) {
                setState(() => _currentDrag = Rect.fromLTWH(local.dx, local.dy, 0, 0));
              }
            },
            onPanUpdate: (d) {
              if (_dragStart == null) return;
              final local = d.localPosition;
              final clampedX = local.dx.clamp(offsetX, offsetX + displayW);
              final clampedY = local.dy.clamp(offsetY, offsetY + displayH);
              final clamped = Offset(clampedX, clampedY);

              setState(() {
                if (_activeRegionIdx != null) {
                  final idx = _activeRegionIdx!;
                  final edge = _activeEdge!;
                  var r = _toDisplay(_regions[idx], scale, imgOffset);

                  if (edge == 'move') {
                    final dx = d.delta.dx;
                    final dy = d.delta.dy;
                    var newLeft = r.left + dx;
                    var newTop = r.top + dy;
                    newLeft = newLeft.clamp(offsetX, offsetX + displayW - r.width);
                    newTop = newTop.clamp(offsetY, offsetY + displayH - r.height);
                    r = Rect.fromLTWH(newLeft, newTop, r.width, r.height);
                  } else {
                    var left = r.left, top = r.top, right = r.right, bottom = r.bottom;
                    if (edge.contains('l') || edge == 'left') left = clampedX;
                    if (edge.contains('r') || edge == 'right') right = clampedX;
                    if (edge.contains('t') || edge == 'top') top = clampedY;
                    if (edge.contains('b') || edge == 'bottom') bottom = clampedY;
                    r = Rect.fromLTRB(
                      math.min(left, right), math.min(top, bottom),
                      math.max(left, right), math.max(top, bottom),
                    );
                  }
                  _regions[idx] = _toVideo(r, scale, imgOffset);
                } else if (_currentDrag != null) {
                  _currentDrag = Rect.fromPoints(
                    Offset(_dragStart!.dx.clamp(offsetX, offsetX + displayW),
                           _dragStart!.dy.clamp(offsetY, offsetY + displayH)),
                    clamped,
                  );
                }
              });
            },
            onPanEnd: (_) {
              if (_currentDrag != null && _currentDrag!.width > 5 && _currentDrag!.height > 5) {
                final r = _toVideo(_currentDrag!, scale, imgOffset);
                if (r.width > 2 && r.height > 2) {
                  // [FIX H-7] 仅在有有效矩形时压栈（此时 _regions 仍为拖动前快照）
                  _pushUndo();
                  _regions.add(r);
                }
              }
              _currentDrag = null;
              _dragStart = null;
              _activeRegionIdx = null;
              _activeEdge = null;
              setState(() {});
            },
            child: Stack(children: [
              Positioned.fill(child: Container(color: Colors.black)),
              Positioned(
                left: offsetX, top: offsetY,
                width: displayW, height: displayH,
                // 按**显示**尺寸封顶解码：帧图由 FramePreview.generateFullFrame
                // 以视频**原生分辨率**抽出（1080p ≈ 8.3MB RGBA、4K ≈ 33MB），
                // 而这里最大只画到 displayW×displayH（对话框内一屏）。
                // 旧实现不给 cacheWidth → 按原生分辨率整帧解码，且同文件 228 行
                // 对同一张图用的是 cacheWidth:960，两份位图会同时挂在 ImageCache 上。
                child: FutureBuilder<String?>(
                  future: widget.fullFrame,
                  builder: (context, snapshot) => Image.file(
                    File(snapshot.data ?? widget.framePath),
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                    cacheWidth: (displayW *
                            MediaQuery.devicePixelRatioOf(ctx))
                        .round()
                        .clamp(1, 4096),
                  ),
                ),
              ),
              Positioned.fill(
                child: CustomPaint(
                  painter: _RegionOverlayPainter(
                    regions: _regions.map((r) => _toDisplay(r, scale, imgOffset)).toList(),
                    currentDrag: _currentDrag,
                    isRemoveMode: widget.cropMode == 'remove',
                    imgRect: Rect.fromLTWH(offsetX, offsetY, displayW, displayH),
                    accentKeep: ctx.sem.success,
                    accentRemove: ctx.sem.danger,
                  ),
                ),
              ),
            ]),
          );
        })),

        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Wrap(spacing: 12, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
              TextButton.icon(
                style: AppDialogAction.styleOf(context, AppDialogActionRole.neutral),
                onPressed: _undoStack.isNotEmpty ? _undo : null,
                icon: const Icon(Icons.undo, size: 18),
                label: Text(zh ? '撤销' : 'Undo'),
              ),
              Text('${_regions.length} ${zh ? "个选区" : "regions"}',
                  style: TextStyle(fontSize: 12, color: cs.outline)),
            ]),
            const SizedBox(height: 8),
            LayoutBuilder(builder: (context, constraints) {
              final cancel = AppDialogAction(
                role: AppDialogActionRole.cancel,
                child: TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(zh ? '取消' : 'Cancel')),
              );
              final save = AppDialogAction(
                role: AppDialogActionRole.primary,
                child: FilledButton(onPressed: () => Navigator.of(context).pop(_regions), child: Text(zh ? '保存' : 'Save')),
              );
              if (constraints.maxWidth >= 260 && MediaQuery.textScalerOf(context).scale(1) <= 1.3) {
                return Row(children: [Expanded(child: cancel), const SizedBox(width: 8), Expanded(child: save)]);
              }
              return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [cancel, const SizedBox(height: 8), save]);
            }),
          ]),
        ),
      ]),
    );
  }
}

class _RegionOverlayPainter extends CustomPainter {
  final List<Rect> regions;
  final Rect? currentDrag;
  final bool isRemoveMode;
  final Rect imgRect;
  /// 裁切框的语义色。CustomPainter 拿不到 ThemeData，所以在构造时由
  /// 调用方从 `ColorScheme.sem` 传进来（原先这里直接写 Colors.green /
  /// Colors.red，换了主题色这两个框永远不会变）。
  final Color accentKeep;
  final Color accentRemove;

  _RegionOverlayPainter({
    required this.regions,
    this.currentDrag,
    required this.isRemoveMode,
    required this.imgRect,
    required this.accentKeep,
    required this.accentRemove,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final allRects = [...regions, ?currentDrag];
    final accentColor = isRemoveMode ? accentRemove : accentKeep;

    if (!isRemoveMode && allRects.isNotEmpty) {
      final dimPaint = Paint()..color = Colors.black.withAlpha(140);
      canvas.drawRect(imgRect, dimPaint);
      final clearPaint = Paint()..blendMode = BlendMode.clear;
      canvas.saveLayer(imgRect, Paint());
      canvas.drawRect(imgRect, dimPaint);
      for (final r in allRects) {
        canvas.drawRect(r, clearPaint);
      }
      canvas.restore();
    }

    final fillPaint = Paint()..color = accentColor.withAlpha(isRemoveMode ? 50 : 30);
    final borderPaint = Paint()
      ..color = accentColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final handlePaint = Paint()..color = accentColor;

    for (final r in allRects) {
      canvas.drawRect(r, fillPaint);
      canvas.drawRect(r, borderPaint);

      const hs = 5.0;
      final handles = [
        r.topLeft, r.topRight, r.bottomLeft, r.bottomRight,
        Offset(r.center.dx, r.top), Offset(r.center.dx, r.bottom),
        Offset(r.left, r.center.dy), Offset(r.right, r.center.dy),
      ];
      for (final h in handles) {
        canvas.drawCircle(h, hs, handlePaint);
      }

      final tp = TextPainter(
        text: TextSpan(
          text: '${r.width.round()}x${r.height.round()}',
          style: TextStyle(color: Colors.white, fontSize: 10, background: Paint()..color = Colors.black54),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(r.left + 4, r.top + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _RegionOverlayPainter old) =>
      !listEquals(old.regions, regions) || // [FIX H-13] Rect 已实现 ==，逐元素比较避免每次父级重建都强制重绘
      old.currentDrag != currentDrag ||
      old.isRemoveMode != isRemoveMode ||
      old.imgRect != imgRect ||
      // 主题切换时语义色会变，必须一起比较，否则换肤后裁切框颜色不刷新
      old.accentKeep != accentKeep ||
      old.accentRemove != accentRemove;
}
