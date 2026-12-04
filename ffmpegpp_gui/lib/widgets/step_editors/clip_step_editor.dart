import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';

import '../../services/frame_preview.dart';
import '../app_slider.dart';
import 'editor_kit.dart';

class ClipStepEditor extends ParamsStepEditor {
  final String videoPath;
  final double videoDuration;

  /// Null uses FramePreview with diagnostics from AppState.
  final Future<String?> Function(String, double, {int width})? generatePreview;

  const ClipStepEditor({
    super.key,
    required super.params,
    required super.onChanged,
    required this.videoPath,
    required this.videoDuration,
    this.generatePreview,
    super.isZh = true,
  });

  @override
  State<ClipStepEditor> createState() => _ClipStepEditorState();
}

class _ClipStepEditorState extends State<ClipStepEditor> with StepEditorState<ClipStepEditor> {
  late TextEditingController _startCtrl;
  late TextEditingController _endCtrl;
  String? _previewPath;
  Timer? _debounceTimer;
  int _previewRequest = 0;
  late String _inputSignature;

  String get _currentInputSignature =>
      '${widget.videoPath}|${widget.videoDuration}|${p["start_time"]}|${p["end_time"]}';

  @override
  void initState() {
    super.initState();
    // end_time 默认值依赖 videoDuration，保持原 putIfAbsent 写法
    p.putIfAbsent('start_time', () => 0.0);
    p.putIfAbsent('end_time', () => widget.videoDuration);
    _startCtrl = TextEditingController(text: _formatTime((p['start_time'] as num?)?.toDouble() ?? 0.0));
    _endCtrl = TextEditingController(text: _formatTime((p['end_time'] as num?)?.toDouble() ?? widget.videoDuration));
    _inputSignature = _currentInputSignature;
    _generatePreview();
  }

  @override
  void didUpdateWidget(covariant ClipStepEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final signature = _currentInputSignature;
    if (signature == _inputSignature) return;
    _inputSignature = signature;
    _startCtrl.text = _formatTime((p['start_time'] as num?)?.toDouble() ?? 0);
    _endCtrl.text = _formatTime((p['end_time'] as num?)?.toDouble() ?? widget.videoDuration);
    _previewPath = null;
    _generatePreview();
  }

  @override
  void dispose() {
    _startCtrl.dispose();
    _endCtrl.dispose();
    _debounceTimer?.cancel();
    super.dispose();
  }

  String _formatTime(double s) {
    final totalMs = (s * 1000).round();
    final h = totalMs ~/ 3600000;
    final m = (totalMs % 3600000) ~/ 60000;
    final sec = (totalMs % 60000) ~/ 1000;
    final ms = totalMs % 1000;
    return '${h.toString().padLeft(2, '0')}:'
        '${m.toString().padLeft(2, '0')}:'
        '${sec.toString().padLeft(2, '0')}.'
        '${ms.toString().padLeft(3, '0')}';
  }

  double _parseTime(String s) {
    try {
      final parts = s.split(':');
      if (parts.length != 3) return -1; // 返回 -1 表示解析失败，避免静默变为 0
      final h = int.parse(parts[0]);
      final m = int.parse(parts[1]);
      final secParts = parts[2].split('.');
      final sec = int.parse(secParts[0]);
      final ms = secParts.length > 1 ? int.parse(secParts[1].padRight(3, '0').substring(0, 3)) : 0;
      return h * 3600.0 + m * 60.0 + sec + ms / 1000.0;
    } catch (_) {
      return -1; // 返回 -1 表示解析失败
    }
  }

  void _notifyChanged() {
    _inputSignature = _currentInputSignature;
    widget.onChanged();
  }

  void _debouncedPreview() {
    _previewRequest++;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), _generatePreview);
  }

  Future<void> _generatePreview() async {
    if (!mounted) return;
    _debounceTimer?.cancel();
    final request = ++_previewRequest;
    final time = (p['start_time'] as num?)?.toDouble() ?? 0.0;
    String? path;
    try {
      final generate = widget.generatePreview;
      path = generate != null
          ? await generate(widget.videoPath, time, width: 480)
          : await FramePreview.generatePreview(
              widget.videoPath, time, width: 480,
              trace: context.read<AppState>().diagnosticTrace,
            );
    } catch (_) {
      // Failed previews remain retryable when the time changes.
    }
    if (!mounted || request != _previewRequest) return;
    setState(() => _previewPath = path);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zh = widget.isZh;
    final dur = widget.videoDuration;
    final start = ((p['start_time'] as num?)?.toDouble() ?? 0.0).clamp(0.0, dur);
    final end = ((p['end_time'] as num?)?.toDouble() ?? dur).clamp(start, dur);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: SingleChildScrollView(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Container(
              width: 320, height: 180, color: Colors.black,
              child: _previewPath != null
                  ? Image.file(
                      File(_previewPath!),
                      fit: BoxFit.contain, width: 320, height: 180, cacheWidth: 960,
                      errorBuilder: (_, _, _) => Center(
                        child: Icon(Icons.image, size: 48, color: cs.outline),
                      ),
                    )
                  : Center(child: Icon(Icons.image, size: 48, color: cs.outline)),
            ),
          ),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(child: TextFormField(
              controller: _startCtrl,
              decoration: InputDecoration(labelText: zh ? '开始时间' : 'Start Time'),
              style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: 'monospace'),
              onChanged: (v) {
                final parsed = _parseTime(v);
                if (parsed < 0) return;
                final t = parsed.clamp(0.0, dur);
                p['start_time'] = t;
                if (t > ((p['end_time'] as num?)?.toDouble() ?? dur)) { p['end_time'] = t; _endCtrl.text = _formatTime(t); }
                setState(() {}); _notifyChanged(); _debouncedPreview();
              },
            )),
            const SizedBox(width: 12),
            Expanded(child: TextFormField(
              controller: _endCtrl,
              decoration: InputDecoration(labelText: zh ? '结束时间' : 'End Time'),
              style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: 'monospace'),
              onChanged: (v) {
                final parsed = _parseTime(v);
                if (parsed < 0) return;
                final t = parsed.clamp(0.0, dur);
                p['end_time'] = t;
                if (t < ((p['start_time'] as num?)?.toDouble() ?? 0.0)) { p['start_time'] = t; _startCtrl.text = _formatTime(t); }
                setState(() {}); _notifyChanged(); _debouncedPreview();
              },
            )),
          ]),
          const SizedBox(height: 8),
          AppRangeSlider(
            values: RangeValues(start, end),
            min: 0, max: dur > 0 ? dur : 1,
            labels: RangeLabels(_formatTime(start), _formatTime(end)),
            onChanged: (v) {
              // 最小间隔 0.1s：start==end 时 ffmpeg 会生成空文件
              var st = v.start;
              var en = v.end;
              if (en - st < 0.1) {
                if (st > 0 && st + 0.1 <= (dur > 0 ? dur : double.infinity)) { en = st + 0.1; }
                else if (en >= 0.1) { st = en - 0.1; }
                else { en = st + 0.1; }
              }
              p['start_time'] = st; p['end_time'] = en;
              _startCtrl.text = _formatTime(st); _endCtrl.text = _formatTime(en);
              setState(() {}); _notifyChanged(); _debouncedPreview();
            },
          ),
          const SizedBox(height: 8),
          Text('${zh ? "时长" : "Duration"}: ${_formatTime(end - start)}', style: TextStyle(fontSize: 13, color: cs.outline)),
        ]),
      ),
    );
  }
}
