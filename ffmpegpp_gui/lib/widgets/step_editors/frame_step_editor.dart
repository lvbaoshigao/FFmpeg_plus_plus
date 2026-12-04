import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state.dart';

import '../../services/frame_preview.dart';
import '../../theme/app_control_style.dart';
import '../app_slider.dart';
import 'editor_kit.dart';

class FrameStepEditor extends ParamsStepEditor {
  final String videoPath;
  final double videoDuration;

  /// Null uses FramePreview with diagnostics from AppState.
  final Future<String?> Function(String, double, {int width})? generatePreview;

  const FrameStepEditor({
    super.key,
    required super.params,
    required super.onChanged,
    required this.videoPath,
    required this.videoDuration,
    this.generatePreview,
    super.isZh = true,
  });

  @override
  State<FrameStepEditor> createState() => _FrameStepEditorState();
}

class _FrameStepEditorState extends State<FrameStepEditor> with StepEditorState<FrameStepEditor> {
  late TextEditingController _timeCtrl, _startCtrl, _endCtrl, _fpsCtrl;
  String? _previewPath;
  Timer? _debounceTimer;
  int _previewRequest = 0;
  bool _loading = false;
  late String _inputSignature;

  String get _currentInputSignature =>
      '${widget.videoPath}|${widget.videoDuration}|${p["time"]}|${p["range_start"]}|${p["range_end"]}|${p["fps_rate"]}|${p["extract_mode"]}';

  static const _formats = ['png', 'jpg', 'bmp'];

  @override
  void initState() {
    super.initState();
    initDefaults(const {'time': 0.0, 'output_format': 'png', 'extract_mode': 'single', 'range_start': 0.0});
    // 依赖 videoDuration 的默认值，保持原 putIfAbsent 写法（与原键序一致）
    p.putIfAbsent('range_end', () => widget.videoDuration);
    p.putIfAbsent('fps_rate', () => 1.0);
    _timeCtrl = TextEditingController(text: _fmt((p['time'] as num?)?.toDouble() ?? 0.0));
    _startCtrl = TextEditingController(text: _fmt((p['range_start'] as num?)?.toDouble() ?? 0.0));
    _endCtrl = TextEditingController(text: _fmt((p['range_end'] as num?)?.toDouble() ?? widget.videoDuration));
    _fpsCtrl = TextEditingController(text: '${(p['fps_rate'] as num?)?.toDouble() ?? 1.0}');
    _inputSignature = _currentInputSignature;
    _generatePreview();
  }

  @override
  void didUpdateWidget(covariant FrameStepEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    final signature = _currentInputSignature;
    if (signature == _inputSignature) return;
    _inputSignature = signature;
    _timeCtrl.text = _fmt((p['time'] as num?)?.toDouble() ?? 0);
    _startCtrl.text = _fmt((p['range_start'] as num?)?.toDouble() ?? 0);
    _endCtrl.text = _fmt((p['range_end'] as num?)?.toDouble() ?? widget.videoDuration);
    _fpsCtrl.text = '${(p["fps_rate"] as num?)?.toDouble() ?? 1.0}';
    _previewPath = null;
    _generatePreview();
  }

  @override
  void dispose() {
    _timeCtrl.dispose(); _startCtrl.dispose(); _endCtrl.dispose(); _fpsCtrl.dispose();
    _debounceTimer?.cancel();
    super.dispose();
  }

  String _fmt(double s) {
    final ms = (s * 1000).round();
    return '${(ms ~/ 3600000).toString().padLeft(2, '0')}:'
        '${((ms % 3600000) ~/ 60000).toString().padLeft(2, '0')}:'
        '${((ms % 60000) ~/ 1000).toString().padLeft(2, '0')}.'
        '${(ms % 1000).toString().padLeft(3, '0')}';
  }

  double _parse(String s) {
    final t = s.trim();
    // 纯数字（如 "5"）按秒解析；否则按 HH:MM:SS[.mmm] 解析
    if (t.isNotEmpty && !t.contains(':') && double.tryParse(t) != null) {
      return double.tryParse(t) ?? 0;
    }
    try {
      final parts = s.split(':');
      if (parts.length != 3) return 0;
      final secParts = parts[2].split('.');
      return int.parse(parts[0]) * 3600.0 + int.parse(parts[1]) * 60.0 +
          int.parse(secParts[0]) + (secParts.length > 1 ? int.parse(secParts[1].padRight(3, '0').substring(0, 3)) / 1000.0 : 0);
    } catch (_) { return 0; }
  }

  void _notifyChanged() {
    _inputSignature = _currentInputSignature;
    widget.onChanged();
  }

  void _debounced() {
    _previewRequest++;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), _generatePreview);
  }

  Future<void> _generatePreview() async {
    if (!mounted) return;
    _debounceTimer?.cancel();
    final request = ++_previewRequest;
    setState(() => _loading = true);
    final t = p['extract_mode'] == 'single' ? (p['time'] as num?)?.toDouble() ?? 0.0 : (p['range_start'] as num?)?.toDouble() ?? 0.0;
    String? path;
    try {
      final generate = widget.generatePreview;
      path = generate != null
          ? await generate(widget.videoPath, t, width: 640)
          : await FramePreview.generatePreview(
              widget.videoPath, t, width: 640,
              trace: context.read<AppState>().diagnosticTrace,
            );
    } catch (_) {
      // Failed previews must clear loading and remain retryable.
    }
    if (!mounted || request != _previewRequest) return;
    setState(() { _previewPath = path; _loading = false; });
  }

  void _updateTime(double t) {
    final c = t.clamp(0.0, widget.videoDuration);
    p['time'] = c;
    _timeCtrl.text = _fmt(c);
    setState(() {}); _notifyChanged(); _debounced();
  }


  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final zh = widget.isZh;
    final dur = widget.videoDuration;
    final mode = p['extract_mode'] as String? ?? 'single';

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(zh ? '提取模式' : 'Mode', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: cs.primary)),
        const SizedBox(height: 8),
        AppControlGroup(
          child: SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'single', label: Text(zh ? '单帧' : 'Single', style: const TextStyle(fontSize: 12)), icon: const Icon(Icons.photo_camera, size: 14)),
              ButtonSegment(value: 'range', label: Text(zh ? '范围' : 'Range', style: const TextStyle(fontSize: 12)), icon: const Icon(Icons.burst_mode, size: 14)),
              ButtonSegment(value: 'all', label: Text(zh ? '全部' : 'All', style: const TextStyle(fontSize: 12)), icon: const Icon(Icons.video_library, size: 14)),
            ],
            selected: {mode},
            onSelectionChanged: (v) {
              setState(() => p['extract_mode'] = v.first);
              _notifyChanged();
              _generatePreview();
            },
            style: const ButtonStyle(visualDensity: VisualDensity.compact),
          ),
        ),
        const SizedBox(height: 8),

        // 预览
        Center(child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 480, maxHeight: 270),
            color: Colors.black,
            child: Stack(alignment: Alignment.center, children: [
              if (_previewPath != null)
                Image.file(
                  File(_previewPath!),
                  fit: BoxFit.contain, width: 480, height: 270,
                  cacheWidth: 1440, gaplessPlayback: true,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.photo_camera_outlined, size: 48,
                    color: cs.outline.withAlpha(100),
                  ),
                ),
              if (_previewPath == null && !_loading)
                Icon(Icons.photo_camera_outlined, size: 48, color: cs.outline.withAlpha(100)),
              if (_loading)
                SizedBox(width: 24, height: 24, child: AppCircularProgressIndicator(strokeWidth: 2, color: cs.primary)),
            ]),
          ),
        )),
        const SizedBox(height: 8),

        if (mode == 'single') ..._buildSingleMode(cs, zh, dur),
        if (mode == 'range') ..._buildRangeMode(cs, zh, dur),
        if (mode == 'all') ..._buildAllMode(cs, zh, dur),

        const SizedBox(height: 8),
        Row(children: [
          SizedBox(width: 120, child: EditorDropdown(
            label: zh ? '格式' : 'Format',
            value: _formats.contains(p['output_format']) ? p['output_format'] as String : _formats.first,
            items: [for (final f in _formats) (f, f.toUpperCase())],
            onChanged: (v) {
              setState(() => p['output_format'] = v);
              _notifyChanged();
            },
          )),
          const SizedBox(width: 12),
          if (mode != 'single')
            Expanded(child: Text(
              zh ? '多帧提取将创建文件夹存放结果' : 'Multi-frame: results saved to a folder',
              style: TextStyle(fontSize: 11, color: cs.outline),
            )),
        ]),
      ]),
    );
  }

  List<Widget> _buildSingleMode(ColorScheme cs, bool zh, double dur) {
    final time = ((p['time'] as num?)?.toDouble() ?? 0.0).clamp(0.0, dur);
    return [
      // 交给 AppSlider 统一外观（原来是就地包一层 SliderTheme 把轨道压到 4、thumb 缩到 7，
      // 与其它页面的滑杆不一致）。
      AppSlider(value: time, min: 0, max: dur > 0 ? dur : 1, onChanged: _updateTime),
      Row(children: [
        Expanded(child: TextFormField(controller: _timeCtrl,
          decoration: InputDecoration(labelText: zh ? '提取时间' : 'Time').copyWith(prefixIcon: const Icon(Icons.access_time, size: 18)),
          style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: 'monospace'),
          onChanged: (v) => _updateTime(_parse(v)),
        )),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        FilledButton.tonalIcon(onPressed: () => _updateTime((time - 1 / 30).clamp(0, dur)),
          icon: const Icon(Icons.skip_previous, size: 16), label: Text(zh ? '上一帧' : 'Prev', style: const TextStyle(fontSize: 12))),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(onPressed: () => _updateTime((time + 1 / 30).clamp(0, dur)),
          icon: const Icon(Icons.skip_next, size: 16), label: Text(zh ? '下一帧' : 'Next', style: const TextStyle(fontSize: 12))),
        const SizedBox(width: 8),
        FilledButton.tonalIcon(onPressed: _generatePreview,
          icon: const Icon(Icons.refresh, size: 16), label: Text(zh ? '刷新' : 'Refresh', style: const TextStyle(fontSize: 12))),
      ]),
    ];
  }

  List<Widget> _buildRangeMode(ColorScheme cs, bool zh, double dur) {
    final rs = ((p['range_start'] as num?)?.toDouble() ?? 0.0).clamp(0.0, dur);
    final re = ((p['range_end'] as num?)?.toDouble() ?? dur).clamp(0.0, dur);
    final fpsRate = (p['fps_rate'] as num?)?.toDouble() ?? 1.0;
    final frameCount = re > rs ? ((re - rs) * fpsRate).ceil() : 0;
    return [
      AppRangeSlider(
        values: RangeValues(rs, re), min: 0, max: dur > 0 ? dur : 1,
        onChanged: (v) {
          setState(() { p['range_start'] = v.start; p['range_end'] = v.end;
            _startCtrl.text = _fmt(v.start); _endCtrl.text = _fmt(v.end); });
          _notifyChanged(); _debounced();
        },
      ),
      Row(children: [
        Expanded(child: TextFormField(controller: _startCtrl,
          decoration: InputDecoration(labelText: zh ? '起始' : 'Start'),
          style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: 'monospace'),
          onChanged: (v) {
            var st = _parse(v).clamp(0, dur);
            final en = (p['range_end'] as num?)?.toDouble() ?? 0;
            // 起始 > 结束 时自动收拢，避免负时长
            if (st > en && en > 0) st = en;
            p['range_start'] = st;
            setState(() {});
            _notifyChanged(); _debounced();
          },
        )),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: Text('→', style: TextStyle(color: cs.outline))),
        Expanded(child: TextFormField(controller: _endCtrl,
          decoration: InputDecoration(labelText: zh ? '结束' : 'End'),
          style: TextStyle(fontSize: 13, color: cs.onSurface, fontFamily: 'monospace'),
          onChanged: (v) {
            var en = _parse(v).clamp(0, dur);
            final st = (p['range_start'] as num?)?.toDouble() ?? 0;
            if (en < st) en = st;
            p['range_end'] = en;
            setState(() {});
            _notifyChanged();
          },
        )),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        Text(zh ? '提取帧率: ' : 'FPS: ', style: TextStyle(fontSize: 13, color: cs.onSurface)),
        SizedBox(width: 80, child: TextFormField(
          controller: _fpsCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'fps'), style: TextStyle(fontSize: 13, color: cs.onSurface),
          onChanged: (v) { p['fps_rate'] = double.tryParse(v) ?? 1.0; setState(() {}); _notifyChanged(); },
        )),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            zh ? '≈ $frameCount 帧' : '≈ $frameCount frames',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: cs.outline),
          ),
        ),
      ]),
    ];
  }

  List<Widget> _buildAllMode(ColorScheme cs, bool zh, double dur) {
    final fpsRate = (p['fps_rate'] as num?)?.toDouble() ?? 1.0;
    final totalFrames = (dur * fpsRate).ceil();
    return [
      Row(children: [
        Text(zh ? '提取帧率: ' : 'FPS: ', style: TextStyle(fontSize: 13, color: cs.onSurface)),
        SizedBox(width: 80, child: TextFormField(
          controller: _fpsCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'fps'), style: TextStyle(fontSize: 13, color: cs.onSurface),
          onChanged: (v) { p['fps_rate'] = double.tryParse(v) ?? 1.0; setState(() {}); _notifyChanged(); },
        )),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            zh ? '≈ $totalFrames 帧 (${dur.toStringAsFixed(1)}s)' : '≈ $totalFrames frames (${dur.toStringAsFixed(1)}s)',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: cs.outline),
          ),
        ),
      ]),
      const SizedBox(height: 8),
      Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: cs.tertiaryContainer.withAlpha(60), borderRadius: BorderRadius.circular(8)),
        child: Row(children: [
          Icon(Icons.info_outline, size: 14, color: cs.tertiary),
          const SizedBox(width: 6),
          Expanded(child: Text(
            zh ? '将提取视频全部帧并保存到以视频名命名的文件夹中' : 'All frames will be saved to a folder named after the video',
            style: TextStyle(fontSize: 11, color: cs.onSurface),
          )),
        ]),
      ),
    ];
  }
}
